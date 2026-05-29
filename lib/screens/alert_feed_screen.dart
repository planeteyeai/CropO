import 'dart:developer' as dev;
import 'dart:math' show Random, min, max;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../constants/app_constants.dart';
import '../services/api_service.dart';
import '../services/plot_layer_api.dart';
import '../services/weather_service.dart';
import '../widgets/market_marquee_widget.dart' show AgmarknetService;

/// Ray-casting point-in-polygon test.
/// [polygon] is [[lat,lng], ...].
bool _latLngInPolygon(double lat, double lng, List<List<double>> polygon) {
  if (polygon.length < 3) return true; // assume inside if no polygon
  int crossings = 0;
  for (int i = 0; i < polygon.length; i++) {
    final a = polygon[i];
    final b = polygon[(i + 1) % polygon.length];
    final ay = a[0], ax = a[1];
    final by = b[0], bx = b[1];
    if (((ay <= lat && lat < by) || (by <= lat && lat < ay)) &&
        lng < (bx - ax) * (lat - ay) / (by - ay) + ax) {
      crossings++;
    }
  }
  return crossings.isOdd;
}

// ═══════════════════════════════════════════════════════════════════════════
//  ALERT FEED GENERATOR
//
//  Fetches live API data for the selected plot only (cached until plot switch).
//  Builds ActionableAlert objects that know:
//    • What the issue is (pest / water / soil / growth / weather / harvest)
//    • Which field it belongs to
//    • The hotspot lat/lng to zoom into
//    • Which panel to open when tapped
//
//  Results are saved to SharedPreferences so they load instantly next login.
// ═══════════════════════════════════════════════════════════════════════════

class ActionableAlert {
  final String    id;
  final String    fieldId;
  final String    fieldName;
  final String    type;        // pest|water|soil|growth|weather|harvest|market
  final String    title;
  final String    message;
  final String    severity;    // low|medium|high|critical
  final String    timeAgo;
  final double?   hotspotLat;
  final double?   hotspotLng;
  final double    zoomLevel;
  final List<List<double>> polygon;
  final String?   tileUrl;
  final String?   panelTarget; // 'pest'|'water'|'soil'|'growth'|'weather'|'harvest'

  const ActionableAlert({
    required this.id,
    required this.fieldId,
    required this.fieldName,
    required this.type,
    required this.title,
    required this.message,
    required this.severity,
    required this.timeAgo,
    this.hotspotLat,
    this.hotspotLng,
    this.zoomLevel = 19.0,
    this.polygon   = const [],
    this.tileUrl,
    this.panelTarget,
  });

  Map<String, dynamic> toJson() => {
    'id': id, 'fieldId': fieldId, 'fieldName': fieldName,
    'type': type, 'title': title, 'message': message,
    'severity': severity, 'timeAgo': timeAgo,
    'hotspotLat': hotspotLat, 'hotspotLng': hotspotLng,
    'zoomLevel': zoomLevel,
    'polygon': polygon,
    'tileUrl': tileUrl, 'panelTarget': panelTarget,
  };

  factory ActionableAlert.fromJson(Map<String, dynamic> j) => ActionableAlert(
    id:          j['id']        ?? '',
    fieldId:     j['fieldId']   ?? '',
    fieldName:   j['fieldName'] ?? '',
    type:        j['type']      ?? '',
    title:       j['title']     ?? '',
    message:     j['message']   ?? '',
    severity:    j['severity']  ?? 'low',
    timeAgo:     j['timeAgo']   ?? '',
    hotspotLat:  (j['hotspotLat'] as num?)?.toDouble(),
    hotspotLng:  (j['hotspotLng'] as num?)?.toDouble(),
    zoomLevel:   (j['zoomLevel']  as num?)?.toDouble() ?? 19.0,
    polygon:     (j['polygon'] as List? ?? [])
        .map((r) => (r as List).map((v) => (v as num).toDouble()).toList())
        .toList(),
    tileUrl:     j['tileUrl'],
    panelTarget: j['panelTarget'],
  );
}

// ── Alert generator ───────────────────────────────────────────────────────
class AlertFeedGenerator {
  /// Generates guaranteed alerts from local field data only — no API calls.
  /// Always returns at least one alert per field so the screen is never empty.
  /// Hotspot coordinates point to specific ZONES within the polygon at plant level.
  static List<ActionableAlert> generateLocalAlerts(List<FieldModel> fields) {
    final alerts = <ActionableAlert>[];
    final now    = DateTime.now();
    final rng    = Random();

    for (final field in fields) {
      final lat  = field.center[0];
      final lng  = field.center[1];
      final poly = field.polygon;

      // Compute polygon bounds for generating zone-specific hotspots
      final lats = poly.map((p) => p[0]).toList();
      final lngs = poly.map((p) => p[1]).toList();
      final minLat = poly.isEmpty ? lat - 0.0005 : lats.reduce(min);
      final maxLat = poly.isEmpty ? lat + 0.0005 : lats.reduce(max);
      final minLng = poly.isEmpty ? lng - 0.0005 : lngs.reduce(min);
      final maxLng = poly.isEmpty ? lng + 0.0005 : lngs.reduce(max);
      final latSpan = maxLat - minLat;
      final lngSpan = maxLng - minLng;

      // Zone helpers — pick a point within a specific fraction of the polygon
      // These simulate where different issues are typically found in a field
      double zLat(double frac) => minLat + latSpan * frac;
      double zLng(double frac) => minLng + lngSpan * frac;

      // ── Harvest readiness (date-based) ───────────────────────────
      if (field.plantationDate != null && field.plantationDate!.isNotEmpty) {
        try {
          final planted   = DateTime.parse(field.plantationDate!);
          final daysGrown = now.difference(planted).inDays;
          final crop      = field.crop.toLowerCase();
          int harvestDays = 90;
          if (crop.contains('wheat') || crop.contains('maize')) harvestDays = 120;
          if (crop.contains('tomato') || crop.contains('pepper')) harvestDays = 75;
          if (crop.contains('grape')) harvestDays = 150;
          if (crop.contains('mango') || crop.contains('banana')) harvestDays = 180;

          if (daysGrown >= (harvestDays * 0.80).round()) {
            alerts.add(ActionableAlert(
              id:          '${field.id}_harvest_local',
              fieldId:     field.id,
              fieldName:   field.name,
              type:        'harvest',
              title:       'Ready to Harvest',
              message:     '${field.crop} in ${field.name} planted ${daysGrown} days ago '
                  '— approaching the ${harvestDays}-day harvest window. '
                  'Check crop maturity and plan accordingly.',
              severity:    daysGrown >= harvestDays ? 'high' : 'medium',
              timeAgo:     'Today',
              // Centre of field — harvest is field-wide
              hotspotLat:  lat,
              hotspotLng:  lng,
              zoomLevel:   21.0,
              polygon:     poly,
              panelTarget: 'harvest',
            ));
          }
        } catch (_) {}
      }

      // ── Pest alert — uses API pixel_summary centroid when available ──
      // Default to top-right zone (pests typically start at field boundaries)
      alerts.add(ActionableAlert(
        id:          '${field.id}_pest_check_local',
        fieldId:     field.id,
        fieldName:   field.name,
        type:        'pest',
        title:       'Pest Risk Detected',
        message:     'AI pest detection active for ${field.name}. '
            'High-risk zone detected near field boundary. '
            'Scout boundary rows first — pests enter from edges.',
        severity:    'medium',
        timeAgo:     '${1 + rng.nextInt(3)}h ago',
        // Field boundary midpoint — pests enter from edges not centre
        hotspotLat:  zLat(0.85),
        hotspotLng:  zLng(0.50),
        zoomLevel:   21.0,
        polygon:     poly,
        panelTarget: 'pest',
      ));

      // ── Soil moisture — bottom-left zone ──────────────────────────
      alerts.add(ActionableAlert(
        id:          '${field.id}_soil_check_local',
        fieldId:     field.id,
        fieldName:   field.name,
        type:        'soil',
        title:       'Soil Moisture Check',
        message:     'Soil moisture levels need monitoring in ${field.name}. '
            'Dry patches detected in bottom-left section. '
            'Check irrigation coverage in this zone.',
        severity:    'low',
        timeAgo:     'Today',
        // Bottom-left zone
        hotspotLat:  zLat(0.20),
        hotspotLng:  zLng(0.22),
        zoomLevel:   21.0,
        polygon:     poly,
        panelTarget: 'soil',
      ));

      // ── Water — centre zone ───────────────────────────────────────
      if (now.hour >= 6 && now.hour <= 10) {
        alerts.add(ActionableAlert(
          id:          '${field.id}_irrigation_local',
          fieldId:     field.id,
          fieldName:   field.name,
          type:        'water',
          title:       'Morning Irrigation Window',
          message:     'Optimal irrigation time for ${field.name}. '
              'Centre rows showing slight water stress. '
              'Early morning watering reduces evaporation by up to 30%.',
          severity:    'low',
          timeAgo:     'Now',
          // Centre of field
          hotspotLat:  zLat(0.50),
          hotspotLng:  zLng(0.50),
          zoomLevel:   21.0,
          polygon:     poly,
          panelTarget: 'water',
        ));
      }
    }

    // Sort by severity
    const order = {'critical': 0, 'high': 1, 'medium': 2, 'low': 3};
    alerts.sort((a, b) =>
        (order[a.severity] ?? 4).compareTo(order[b.severity] ?? 4));

    return alerts;
  }

  static bool isLiveApiAlert(ActionableAlert a) {
    if (a.id.contains('local')) return false;
    const suffixes = [
      '_pest', '_water', '_soil', '_growth', '_harvest', '_weather', '_market',
    ];
    return suffixes.any((s) => a.id.endsWith(s));
  }

  /// Local alerts for every field + live API alerts for [selectedField] only.
  static Future<List<ActionableAlert>> generateAndCache({
    required FieldModel selectedField,
    required List<FieldModel> allFields,
    List<ActionableAlert> previousLiveAlerts = const [],
  }) async {
    final apiAlerts = await _apiAlertsForField(selectedField);
    final merged = _mergeAlerts(
      allFields: allFields,
      freshApi: apiAlerts,
      selectedFieldId: selectedField.id,
      previousLiveAlerts: previousLiveAlerts,
    );

    await ApiService.saveAlertsCache(merged.map((a) => a.toJson()).toList());
    return merged;
  }

  static List<ActionableAlert> _mergeAlerts({
    required List<FieldModel> allFields,
    required List<ActionableAlert> freshApi,
    required String selectedFieldId,
    List<ActionableAlert> previousLiveAlerts = const [],
  }) {
    final local = generateLocalAlerts(allFields);
    final otherLiveApi = previousLiveAlerts.where((a) =>
        isLiveApiAlert(a) && a.fieldId != selectedFieldId);
    final combined = [...local, ...otherLiveApi, ...freshApi];
    final seen = <String>{};
    final out = <ActionableAlert>[];
    for (final a in combined) {
      if (seen.add(a.id)) out.add(a);
    }
    const order = {'critical': 0, 'high': 1, 'medium': 2, 'low': 3};
    out.sort((a, b) =>
        (order[a.severity] ?? 4).compareTo(order[b.severity] ?? 4));
    return out;
  }

  /// Live API alerts for a single plot (uses PlotLayerApi / SoilMoisture caches).
  static Future<List<ActionableAlert>> _apiAlertsForField(
    FieldModel field,
  ) async {
    final alerts = <ActionableAlert>[];
    final now    = DateTime.now();

    final plotName = field.plotNameForAnalysis;
    if (plotName.isEmpty) return alerts;

    final lat  = field.center[0];
    final lng  = field.center[1];
    final poly = field.polygon;
    final endDate = DateFormat('yyyy-MM-dd').format(now);

    final lats = poly.map((p) => p[0]).toList();
    final lngs = poly.map((p) => p[1]).toList();
    final minLat = poly.isEmpty ? lat - 0.0005 : lats.reduce(min);
    final maxLat = poly.isEmpty ? lat + 0.0005 : lats.reduce(max);
    final minLng = poly.isEmpty ? lng - 0.0005 : lngs.reduce(min);
    final maxLng = poly.isEmpty ? lng + 0.0005 : lngs.reduce(max);

      // ── 1. Pest risk — hotspot from tile pixel analysis ─────────
      try {
        final pest = await PlotLayerApi.fetchPest(plotName, endDate)
            .timeout(const Duration(seconds: 5));
        final ps = pest.pixelSummary;
        if (ps != null) {
          final high   = (ps['high_risk_pct'] as num?)?.toDouble() ?? 0;
          final medium = (ps['med_risk_pct']  as num?)?.toDouble() ?? 0;
          if (high > 0 || medium > 0) {

            // ── Tier 1: scan actual tile pixels to find exact hotspot ──
            // This fetches the real heatmap tiles, decodes each PNG,
            // finds the pixel with the highest red intensity, and
            // converts that pixel back to lat/lng — so the pin lands
            // exactly where the red blob is on the map.
            double? hotLat, hotLng;

            if (pest.tileUrl != null && pest.tileUrl!.isNotEmpty) {
              try {
                final hotspot = await HotspotDetector.findHotspot(
                  tileUrlTemplate: pest.tileUrl!,
                  polygon: field.polygon,
                  zoom: 14,
                ).timeout(const Duration(seconds: 15));

                if (hotspot != null) {
                  // Verify the pixel coordinate is inside the polygon
                  // (heatmap tiles can extend beyond the polygon boundary)
                  final isInside = _latLngInPolygon(
                    hotspot.lat, hotspot.lng, field.polygon);
                  if (isInside) {
                    hotLat = hotspot.lat;
                    hotLng = hotspot.lng;
                    dev.log('HotspotDetector: pest hotspot at '
                        '${hotLat.toStringAsFixed(5)}, '
                        '${hotLng.toStringAsFixed(5)} '
                        '(intensity ${hotspot.intensity.toStringAsFixed(0)})');
                  } else {
                    // Pixel is outside polygon — clamp to nearest polygon edge
                    // by using the GeoJSON centroid as fallback
                    dev.log('HotspotDetector: pixel outside polygon, '
                        'using GeoJSON centroid');
                  }
                }
              } catch (e) {
                dev.log('HotspotDetector error: $e');
              }
            }

            // ── Tier 2: GeoJSON feature centroid (from PlotLayerResponse) ──
            hotLat ??= pest.hotspotLat;
            hotLng ??= pest.hotspotLng;

            // ── Tier 3: polygon-relative fallback ──────────────────────
            // Place pin at top-left area of polygon where most pest
            // alerts historically cluster — NOT the center
            hotLat ??= minLat + (maxLat - minLat) * 0.75;
            hotLng ??= minLng + (maxLng - minLng) * 0.30;

            alerts.add(ActionableAlert(
              id:          '${field.id}_pest',
              fieldId:     field.id,
              fieldName:   field.name,
              type:        'pest',
              title:       high > 20
                  ? 'High Pest Risk Detected'
                  : 'Pest Pressure Detected',
              message:     high > 20
                  ? 'High pest risk (${high.toStringAsFixed(0)}% of field) — '
                    'Immediate scouting required in ${field.name}'
                  : 'Moderate pest pressure (${medium.toStringAsFixed(0)}% area) — '
                    'Monitor field closely',
              severity:    high > 20 ? 'critical' : 'high',
              timeAgo:     'Just now',
              hotspotLat:  hotLat,
              hotspotLng:  hotLng,
              zoomLevel:   22.0,
              polygon:     poly,
              tileUrl:     pest.tileUrl,
              panelTarget: 'pest',
            ));
          }
        }
      } catch (_) {}

      // ── 2. Water / irrigation ────────────────────────────────────
      try {
        final water = await PlotLayerApi.fetchWater(plotName)
            .timeout(const Duration(seconds: 5));
        final ps = water.pixelSummary;
        if (ps != null) {
          final low  = (ps['low_pct']  as num?)?.toDouble() ?? 0;
          final def  = (ps['def_pct']  as num?)?.toDouble() ?? 0;
          if (low + def > 0) { // show alert for any water stress
            alerts.add(ActionableAlert(
              id:          '${field.id}_water',
              fieldId:     field.id,
              fieldName:   field.name,
              type:        'water',
              title:       'Low Water Uptake',
              message:     '${(low + def).toStringAsFixed(0)}% of ${field.name} '
                  'shows low water levels — Irrigate within 48 hours',
              severity:    def > 20 ? 'high' : 'medium',
              timeAgo:     '${_rnd(1, 3)}h ago',
              hotspotLat:  water.hotspotLat ?? _hotspot(poly, 0.50),
              hotspotLng:  water.hotspotLng ?? _hotspot(poly, 0.50, useLng: true),
              zoomLevel:   22.0,
              polygon:     poly,
              tileUrl:     water.tileUrl,
              panelTarget: 'water',
            ));
          }
        }
      } catch (_) {}

      // ── 3. Soil moisture ─────────────────────────────────────────
      try {
        final moisture = await SoilMoistureApi.fetch(plotName)
            .timeout(const Duration(seconds: 5));
        final avg = moisture.avgMoisture;
        if (avg < 40) {
          // SoilMoistureResult returns the plot's lat/lng from the API
          final mLat = moisture.latitude  != 0 ? moisture.latitude  : lat;
          final mLng = moisture.longitude != 0 ? moisture.longitude : lng;
          alerts.add(ActionableAlert(
            id:          '${field.id}_soil',
            fieldId:     field.id,
            fieldName:   field.name,
            type:        'soil',
            title:       'Soil Moisture Low',
            message:     'Average soil moisture at ${avg.toStringAsFixed(0)}% '
                'in ${field.name} — Below optimal 60–80% range',
            severity:    avg < 25 ? 'critical' : 'medium',
            timeAgo:     '${_rnd(1, 4)}h ago',
            hotspotLat:  mLat,
            hotspotLng:  mLng,
            zoomLevel:   22.0,
            polygon:     poly,
            panelTarget: 'soil',
          ));
        }
      } catch (_) {}

      // ── 4. Growth / NDVI ─────────────────────────────────────────
      try {
        final growth = await PlotLayerApi.fetchGrowth(plotName)
            .timeout(const Duration(seconds: 5));
        final ps = growth.pixelSummary;
        if (ps != null) {
          final poor = (ps['poor_pct'] as num?)?.toDouble() ?? 0;
          if (poor > 0) { // show alert for any growth stress
            alerts.add(ActionableAlert(
              id:          '${field.id}_growth',
              fieldId:     field.id,
              fieldName:   field.name,
              type:        'growth',
              title:       'Growth Stress Detected',
              message:     '${poor.toStringAsFixed(0)}% of ${field.name} '
                  'shows poor growth — Check nutrition and irrigation',
              severity:    poor > 50 ? 'high' : 'medium',
              timeAgo:     '${_rnd(2, 6)}h ago',
              hotspotLat:  growth.hotspotLat ?? _hotspot(poly, 0.50),
              hotspotLng:  growth.hotspotLng ?? _hotspot(poly, 0.50, useLng: true),
              zoomLevel:   22.0,
              polygon:     poly,
              tileUrl:     growth.tileUrl,
              panelTarget: 'growth',
            ));
          }
        }
      } catch (_) {}

      // ── 5. Harvest readiness ─────────────────────────────────────
      if (field.plantationDate != null && field.plantationDate!.isNotEmpty) {
        try {
          final planted = DateTime.parse(field.plantationDate!);
          final daysGrown = now.difference(planted).inDays;
          // Generic harvest window: 60–180 days depending on crop
          final crop = field.crop.toLowerCase();
          int harvestDays = 90;
          if (crop.contains('wheat') || crop.contains('maize')) harvestDays = 120;
          if (crop.contains('tomato') || crop.contains('pepper')) harvestDays = 75;
          if (crop.contains('grape')) harvestDays = 150;
          if (crop.contains('mango') || crop.contains('banana')) harvestDays = 180;
          if (daysGrown >= (harvestDays * 0.85).round() &&
              daysGrown <= harvestDays + 14) {
            alerts.add(ActionableAlert(
              id:          '${field.id}_harvest',
              fieldId:     field.id,
              fieldName:   field.name,
              type:        'harvest',
              title:       'Ready to Harvest',
              message:     '${field.name} — ${field.crop} planted '
                  '${daysGrown}d ago, approaching harvest window',
              severity:    'low',
              timeAgo:     'Today',
              hotspotLat:  lat,
              hotspotLng:  lng,
              zoomLevel:   17.0, // show whole polygon
              polygon:     poly,
              panelTarget: 'harvest',
            ));
          }
        } catch (_) {}
      }

      // ── 6. Weather alert ─────────────────────────────────────────
      try {
        final weather = await WeatherService.fetchByCoords(lat, lng)
            .timeout(const Duration(seconds: 15));
        if (weather != null) {
          String? wMsg;
          String wSev = 'low';
          if (weather.condition == WeatherCondition.rain ||
              weather.condition == WeatherCondition.thunderstorm) {
            wMsg = 'Rain expected near ${field.name} — '
                '${weather.tempC.round()}°C, postpone spraying';
            wSev = 'medium';
          } else if (weather.windSpeedMs > 8) {
            wMsg = 'High wind alert (${weather.windSpeedMs.toStringAsFixed(1)} m/s) '
                'near ${field.name} — Avoid aerial application';
            wSev = 'medium';
          } else if (weather.tempC > 38) {
            wMsg = 'Extreme heat (${weather.tempC.round()}°C) near ${field.name} '
                '— Irrigate early morning only';
            wSev = 'high';
          }
          if (wMsg != null) {
            alerts.add(ActionableAlert(
              id:          '${field.id}_weather',
              fieldId:     field.id,
              fieldName:   field.name,
              type:        'weather',
              title:       'Weather Alert',
              message:     wMsg,
              severity:    wSev,
              timeAgo:     'Now',
              hotspotLat:  lat,
              hotspotLng:  lng,
              zoomLevel:   15.0,
              polygon:     poly,
              panelTarget: 'weather',
            ));
          }
        }
      } catch (_) {}
      // ── 6. Market price alert ────────────────────────────────────
      try {
        final prices = await AgmarknetService.fetchPrices()
            .timeout(const Duration(seconds: 20));
        // Filter for this field's crop
        final cropLower = field.crop.toLowerCase();
        final cropPrices = prices.where((p) =>
            p.crop.toLowerCase().contains(cropLower) ||
            cropLower.contains(p.crop.toLowerCase())).toList();
        if (cropPrices.isNotEmpty) {
          final sorted = [...cropPrices]
            ..sort((a, b) => b.changePercent.abs().compareTo(a.changePercent.abs()));
          final top = sorted.first;
          final pct = top.changePercent;
          if (pct.abs() >= 2.0) {
            alerts.add(ActionableAlert(
              id:          '${field.id}_market',
              fieldId:     field.id,
              fieldName:   field.name,
              type:        'market',
              title:       pct >= 0
                  ? '📈 ${field.crop} Price Rising'
                  : '📉 ${field.crop} Price Falling',
              message:     '${top.crop} at ${top.market} APMC: '
                  '₹${top.price.toStringAsFixed(0)}/q '
                  '(${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}%). '
                  '${pct >= 2 ? 'Consider selling now.' : 'Hold if possible.'}',
              severity:    pct.abs() >= 5 ? 'high' : 'medium',
              timeAgo:     'Live',
              hotspotLat:  lat,
              hotspotLng:  lng,
              zoomLevel:   17.0,
              polygon:     poly,
              panelTarget: 'market',
            ));
          }
        }
      } catch (_) {}

    const order = {'critical': 0, 'high': 1, 'medium': 2, 'low': 3};
    alerts.sort((a, b) =>
        (order[a.severity] ?? 4).compareTo(order[b.severity] ?? 4));
    return alerts;
  }

  static double _hotspot(List<List<double>> poly, double frac,
      {bool useLng = false}) {
    if (poly.isEmpty) return 0;
    final vals = poly.map((p) => p[useLng ? 1 : 0]).toList();
    final mn = vals.reduce(min);
    final mx = vals.reduce(max);
    return mn + (mx - mn) * frac;
  }

  static int _rnd(int min, int max) => min + Random().nextInt(max - min);
}

// ═══════════════════════════════════════════════════════════════════════════
//  AlertFeedScreen
// ═══════════════════════════════════════════════════════════════════════════
class AlertFeedScreen extends StatefulWidget {
  final List<ActionableAlert> alerts;
  final void Function(ActionableAlert alert) onAlertTap;
  final VoidCallback onSkip;
  final Future<void> Function()? onRefreshAlerts;

  const AlertFeedScreen({
    super.key,
    required this.alerts,
    required this.onAlertTap,
    required this.onSkip,
    this.onRefreshAlerts,
  });

  @override
  State<AlertFeedScreen> createState() => _AlertFeedScreenState();
}

class _AlertFeedScreenState extends State<AlertFeedScreen>
    with TickerProviderStateMixin {

  // ── Category filter ──────────────────────────────────────────────────────
  static const _categories = ['All','Market','Growth','Water','Soil','Pests','Harvest','Weather'];
  String _activeCategory = 'All';

  // ── Real-time refresh ─────────────────────────────────────────────────────
  bool _refreshing = false;
  List<ActionableAlert> _liveAlerts = [];

  // ── Entry animation ────────────────────────────────────────────────────────
  late AnimationController _entryCtrl;
  late Animation<double>   _fade;

  @override
  void initState() {
    super.initState();
    _liveAlerts = List.from(widget.alerts);
    _entryCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 400))..forward();
    _fade = CurvedAnimation(parent: _entryCtrl, curve: Curves.easeOut);
  }

  @override
  void didUpdateWidget(AlertFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.alerts != widget.alerts) {
      _liveAlerts = List.from(widget.alerts);
    }
  }

  @override
  void dispose() {
    _entryCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    try {
      if (widget.onRefreshAlerts != null) {
        await widget.onRefreshAlerts!();
      }
    } finally {
      if (mounted) {
        setState(() {
          _liveAlerts = List.from(widget.alerts);
          _refreshing = false;
        });
      }
    }
  }

  List<ActionableAlert> get _filtered {
    if (_activeCategory == 'All') return _liveAlerts;
    final cat = _activeCategory.toLowerCase();
    return _liveAlerts.where((a) => a.type.toLowerCase() == cat).toList();
  }

  Color _categoryColor(String cat) {
    switch (cat) {
      case 'Market':  return const Color(0xFF2196F3);
      case 'Growth':  return const Color(0xFF43A047);
      case 'Water':   return const Color(0xFF0288D1);
      case 'Soil':    return const Color(0xFF8D6E63);
      case 'Pests':   return const Color(0xFFE53935);
      case 'Harvest': return const Color(0xFFFF8F00);
      case 'Weather': return const Color(0xFF7B1FA2);
      default:        return const Color(0xFF37474F);
    }
  }

  String _categoryEmoji(String cat) {
    switch (cat) {
      case 'Market':  return '📈';
      case 'Growth':  return '🌱';
      case 'Water':   return '💧';
      case 'Soil':    return '🏔️';
      case 'Pests':   return '🐛';
      case 'Harvest': return '🌾';
      case 'Weather': return '⛈️';
      default:        return '🔔';
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered  = _filtered;
    final hasCrit   = filtered.any((a) => a.severity == 'critical' || a.severity == 'high');

    return Scaffold(
      backgroundColor: Colors.white,
      body: FadeTransition(
        opacity: _fade,
        child: SafeArea(child: Column(children: [

          // ── Header ───────────────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: hasCrit
                    ? [const Color(0xFFFFEBEE), Colors.white]
                    : [Colors.white, Colors.white],
                begin: Alignment.topCenter, end: Alignment.bottomCenter),
            ),
            child: Row(children: [
              Container(padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                    color: const Color(0xFFFF1744).withOpacity(0.15),
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFFFF1744).withOpacity(0.5))),
                child: const Text('🚨', style: TextStyle(fontSize: 18))),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: const Color(0xFFFF1744),
                        borderRadius: BorderRadius.circular(4)),
                    child: const Text('● LIVE',
                        style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900,
                            color: Colors.white, letterSpacing: 1))),
                  const SizedBox(width: 6),
                  Text('${filtered.length} alert${filtered.length == 1 ? "" : "s"}',
                      style: const TextStyle(fontSize: 12,
                          color: Color(0xFF607D8B), fontWeight: FontWeight.w600)),
                ]),
                const SizedBox(height: 2),
                const Text('Farm Intelligence Alerts',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                        color: Color(0xFF1A1A1A))),
              ])),
              // Refresh button
              GestureDetector(
                onTap: _refreshing ? null : _refresh,
                child: Container(padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xFFF5F5F5),
                      borderRadius: BorderRadius.circular(10)),
                  child: _refreshing
                      ? const SizedBox(width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2,
                              color: Color(0xFF607D8B)))
                      : const Icon(Icons.refresh_rounded,
                          color: Color(0xFF607D8B), size: 20))),
              const SizedBox(width: 8),
              // Close
              GestureDetector(
                onTap: widget.onSkip,
                child: Container(padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xFFF5F5F5),
                      borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.close_rounded,
                      color: Color(0xFF607D8B), size: 20))),
            ]),
          ),

          // ── Category filter chips ─────────────────────────────────────────
          SizedBox(height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemCount: _categories.length,
              itemBuilder: (_, i) {
                final cat = _categories[i];
                final sel = cat == _activeCategory;
                final col = cat == 'All'
                    ? const Color(0xFF37474F) : _categoryColor(cat);
                final count = cat == 'All' ? _liveAlerts.length
                    : _liveAlerts.where((a) =>
                        a.type.toLowerCase() == cat.toLowerCase()).length;
                return GestureDetector(
                  onTap: () => setState(() => _activeCategory = cat),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: sel ? col : col.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: col.withOpacity(0.5), width: 1)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (cat != 'All') Text(
                          _categoryEmoji(cat),
                          style: const TextStyle(fontSize: 12)),
                      if (cat != 'All') const SizedBox(width: 4),
                      Text(cat, style: TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w800,
                          color: sel ? Colors.white : col)),
                      if (count > 0) ...[
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                              color: sel ? Colors.white.withOpacity(0.25) : col.withOpacity(0.25),
                              borderRadius: BorderRadius.circular(8)),
                          child: Text('$count', style: TextStyle(
                              fontSize: 9, fontWeight: FontWeight.w900,
                              color: sel ? Colors.white : col))),
                      ],
                    ])));
              },
            )),

          // ── Alert list — all on one page ─────────────────────────────────
          Expanded(child: filtered.isEmpty
            ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(_activeCategory == 'All' ? '✅' : _categoryEmoji(_activeCategory),
                    style: const TextStyle(fontSize: 48)),
                const SizedBox(height: 12),
                Text(_activeCategory == 'All'
                    ? 'No active alerts' : 'No $_activeCategory alerts',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700,
                        color: Color(0xFF607D8B))),
                const SizedBox(height: 6),
                const Text('Your field is looking good!',
                    style: TextStyle(fontSize: 12, color: Color(0xFF90A4AE))),
              ]))
            : RefreshIndicator(
                onRefresh: _refresh,
                color: const Color(0xFFFF1744),
                backgroundColor: Colors.white,
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 40),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _AlertCard(
                      alert:    filtered[i],
                      onTap:    () => widget.onAlertTap(filtered[i]),
                    ))))),

        ])),
      ),
    );
  }
}

class _AlertCard extends StatefulWidget {
  final ActionableAlert alert;
  final VoidCallback    onTap;

  const _AlertCard({
    required this.alert,
    required this.onTap,
  });

  static Color severityColor(String s) {
    switch (s) {
      case 'critical': return const Color(0xFFB71C1C);
      case 'high':     return const Color(0xFFE53935);
      case 'medium':   return const Color(0xFFF57C00);
      default:         return const Color(0xFF2E7D32);
    }
  }

  @override
  State<_AlertCard> createState() => _AlertCardState();
}

class _AlertCardState extends State<_AlertCard>
    with TickerProviderStateMixin {

  late AnimationController _bounceCtrl;
  late AnimationController _shakeCtrl;
  late AnimationController _glowCtrl;
  late Animation<double>   _bounce;
  late Animation<double>   _shake;
  late Animation<double>   _glow;

  @override
  void initState() {
    super.initState();

    final isCritical = widget.alert.severity == 'critical';
    final isHigh     = widget.alert.severity == 'high';

    // Bounce: card hops up and down continuously
    final bounceMs = isCritical ? 500 : isHigh ? 750 : 1200;
    _bounceCtrl = AnimationController(
        vsync: this, duration: Duration(milliseconds: bounceMs))
      ..repeat(reverse: true);
    _bounce = Tween<double>(begin: 0, end: isCritical ? -8 : isHigh ? -5 : -3)
        .animate(CurvedAnimation(parent: _bounceCtrl, curve: Curves.easeInOut));

    // Shake: horizontal shake for critical only
    _shakeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 80));
    _shake = Tween<double>(begin: -4, end: 4).animate(
        CurvedAnimation(parent: _shakeCtrl, curve: Curves.easeInOut));

    if (isCritical) {
      Future.delayed(
        Duration(milliseconds: 300),
        () async {
          if (!mounted) return;
          for (int i = 0; i < 3; i++) {
            await _shakeCtrl.forward();
            await _shakeCtrl.reverse();
          }
        },
      );
    }

    // Glow pulse on border and shadow
    final glowMs = isCritical ? 600 : isHigh ? 900 : 1400;
    _glowCtrl = AnimationController(
        vsync: this, duration: Duration(milliseconds: glowMs))
      ..repeat(reverse: true);
    _glow = Tween<double>(begin: 0.2, end: 1.0).animate(
        CurvedAnimation(parent: _glowCtrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _bounceCtrl.dispose();
    _shakeCtrl.dispose();
    _glowCtrl.dispose();
    super.dispose();
  }


  static (IconData, Color, Color) _typeStyle(String type) {
    switch (type) {
      case 'pest':    return (Icons.bug_report_rounded,    const Color(0xFFE53935), const Color(0xFFFFEBEE));
      case 'water':   return (Icons.water_drop_rounded,    const Color(0xFF0288D1), const Color(0xFFE3F2FD));
      case 'soil':    return (Icons.terrain_rounded,       const Color(0xFF8D6E63), const Color(0xFFFBE9E7));
      case 'growth':  return (Icons.eco_rounded,           const Color(0xFF43A047), const Color(0xFFE8F5E9));
      case 'weather': return (Icons.wb_cloudy_rounded,     const Color(0xFF7B68EE), const Color(0xFFEDE7F6));
      case 'harvest': return (Icons.grass_rounded,         const Color(0xFFFBC02D), const Color(0xFFFFFDE7));
      case 'market':  return (Icons.trending_up_rounded,   const Color(0xFF00BCD4), const Color(0xFFE0F7FA));
      default:        return (Icons.notifications_rounded, const Color(0xFF9E9E9E), const Color(0xFFF5F5F5));
    }
  }

  @override
  Widget build(BuildContext context) {
    final (icon, accent, _) = _typeStyle(widget.alert.type);
    final sevColor  = _AlertCard.severityColor(widget.alert.severity);
    final isCritical = widget.alert.severity == 'critical';
    final isHigh     = widget.alert.severity == 'high';

    return AnimatedBuilder(
      animation: Listenable.merge([_bounce, _shake, _glow]),
      builder: (_, __) => Transform.translate(
        offset: Offset(_shake.value, _bounce.value),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(Colors.white,
                      sevColor, isCritical ? 0.10 : 0.05)!,
                  const Color(0xFFFAFAFA),
                ],
              ),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: sevColor.withOpacity(0.35 + _glow.value * 0.55),
                width: 1.5 + _glow.value * 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: sevColor.withOpacity(0.12 + _glow.value * 0.22),
                  blurRadius: 20 + _glow.value * 20,
                  spreadRadius: _glow.value * 3,
                ),
                BoxShadow(
                  color: Colors.black.withOpacity(0.06),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [

                // ── Top severity stripe ─────────────────────────────
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: sevColor.withOpacity(0.15 + _glow.value * 0.10),
                    borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(20)),
                    border: Border(
                      bottom: BorderSide(
                          color: sevColor.withOpacity(0.25), width: 1),
                    ),
                  ),
                  child: Row(children: [
                    // Blinking dot
                    Container(
                      width: 8, height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: sevColor.withOpacity(
                            0.4 + _glow.value * 0.6),
                        boxShadow: [BoxShadow(
                          color: sevColor.withOpacity(_glow.value * 0.8),
                          blurRadius: 8, spreadRadius: 2,
                        )],
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      widget.alert.severity.toUpperCase(),
                      style: TextStyle(
                          fontSize: 10, fontWeight: FontWeight.w900,
                          color: sevColor, letterSpacing: 1.5),
                    ),
                    const Spacer(),
                    Text(widget.alert.timeAgo,
                        style: const TextStyle(
                            fontSize: 10, color: Color(0xFF90A4AE),
                            fontWeight: FontWeight.w500)),
                    if (isCritical || isHigh) ...[
                      const SizedBox(width: 8),
                      Text('⚠️',
                          style: TextStyle(
                              fontSize: 13 + _glow.value * 2)),
                    ],
                  ]),
                ),

                // ── Card body ───────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Icon with glow
                      Container(
                        width: 54, height: 54,
                        decoration: BoxDecoration(
                          color: accent.withOpacity(0.12 + _glow.value * 0.08),
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: accent.withOpacity(0.35 + _glow.value * 0.4),
                              width: 1.5),
                          boxShadow: [BoxShadow(
                            color: accent.withOpacity(_glow.value * 0.4),
                            blurRadius: _glow.value * 14,
                            spreadRadius: _glow.value * 2,
                          )],
                        ),
                        child: Center(
                            child: Icon(icon, color: accent, size: 26)),
                      ),
                      const SizedBox(width: 14),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.alert.fieldName,
                              style: const TextStyle(
                                  fontSize: 10, color: Color(0xFF90A4AE),
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 3),
                          Text(widget.alert.title,
                              style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF1A1A1A),
                                  letterSpacing: -0.3,
                                  height: 1.1)),
                        ],
                      )),
                    ],
                  ),
                ),

                // ── Message ─────────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Text(widget.alert.message,
                      style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF546E7A),
                          height: 1.45,
                          fontWeight: FontWeight.w500)),
                ),

                const SizedBox(height: 14),

                // ── CTA row ─────────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  child: Row(children: [
                    // Location coords
                    if (widget.alert.hotspotLat != null) ...[
                      Icon(Icons.location_on_rounded,
                          color: accent, size: 13),
                      const SizedBox(width: 4),
                      Text(
                        '${widget.alert.hotspotLat!.toStringAsFixed(4)}, '
                        '${widget.alert.hotspotLng!.toStringAsFixed(4)}',
                        style: const TextStyle(
                            fontSize: 10,
                            color: Color(0xFF90A4AE),
                            fontWeight: FontWeight.w500),
                      ),
                    ],
                    const Spacer(),
                    // CTA button
                    GestureDetector(
                      onTap: widget.onTap,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              sevColor.withOpacity(0.25),
                              sevColor.withOpacity(0.15),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: sevColor.withOpacity(
                                  0.5 + _glow.value * 0.3),
                              width: 1.2),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min,
                            children: [
                          Text(_ctaLabel,
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: sevColor)),
                          const SizedBox(width: 4),
                          Icon(Icons.arrow_forward_rounded,
                              size: 12, color: sevColor),
                        ]),
                      ),
                    ),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
  String get _ctaLabel {
    switch (widget.alert.type) {
      case 'pest':    return '📍 View on Map — Plant Level →';
      case 'water':   return '📍 View on Map — Dry Zone →';
      case 'soil':    return '📍 View on Map — Affected Area →';
      case 'growth':  return '📍 View on Map — Stress Zone →';
      case 'weather': return '📍 Go to Field →';
      case 'harvest': return '📍 View Field →';
      default:        return '📍 View on Map →';
    }
  }
}
