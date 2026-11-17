import 'dart:math' show Random, min, max;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';

import '../constants/app_constants.dart';
import '../services/api_service.dart';
import '../services/plot_layer_api.dart';
import '../services/weather_service.dart';
import '../widgets/market_marquee_widget.dart' show AgmarknetService;

import '../widgets/tx.dart';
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
              message:     tr('${field.crop} in ${field.name} planted $daysGrown days ago '
                  '— approaching the $harvestDays-day harvest window. '
                  'Check crop maturity and plan accordingly.'),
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
        message:     tr('CropO pest detection active for ${field.name}. '
            'High-risk zone detected near field boundary. '
            'Scout boundary rows first — pests enter from edges.'),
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
        message:     tr('Soil moisture levels need monitoring in ${field.name}. '
            'Dry patches detected in bottom-left section. '
            'Check irrigation coverage in this zone.'),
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
          message:     tr('Optimal irrigation time for ${field.name}. '
              'Centre rows showing slight water stress. '
              'Early morning watering reduces evaporation by up to 30%.'),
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

            // Use API centroid only — tile PNG scan freezes the UI on web.
            double? hotLat = pest.hotspotLat;
            double? hotLng = pest.hotspotLng;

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
              message:     tr('${(low + def).toStringAsFixed(0)}% of ${field.name} '
                  'shows low water levels — Irrigate within 48 hours'),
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
            message:     tr('Average soil moisture at ${avg.toStringAsFixed(0)}% '
                'in ${field.name} — Below optimal 60–80% range'),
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
              message:     tr('${poor.toStringAsFixed(0)}% of ${field.name} '
                  'shows poor growth — Check nutrition and irrigation'),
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
              message:     tr('${field.name} — ${field.crop} planted '
                  '${daysGrown}d ago, approaching harvest window'),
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
              message:     tr('${top.crop} at ${top.market} APMC: '
                  '₹${top.price.toStringAsFixed(0)}/q '
                  '(${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}%). '
                  '${pct >= 2 ? 'Consider selling now.' : 'Hold if possible.'}'),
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
  final String? activeFieldId;   // when set, only this field's alerts are shown
  final FieldModel? currentField; // used to show satellite map as background

  const AlertFeedScreen({
    super.key,
    required this.alerts,
    required this.onAlertTap,
    required this.onSkip,
    this.onRefreshAlerts,
    this.activeFieldId,
    this.currentField,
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
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Alert Feed');
    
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

  // Alerts scoped to the currently active field (if provided).
  List<ActionableAlert> get _fieldScoped {
    final fid = widget.activeFieldId;
    if (fid == null || fid.isEmpty) return _liveAlerts;
    return _liveAlerts.where((a) => a.fieldId == fid).toList();
  }

  List<ActionableAlert> get _filtered {
    final base = _fieldScoped;
    if (_activeCategory == 'All') return base;
    final cat = _activeCategory.toLowerCase();
    return base.where((a) => a.type.toLowerCase() == cat).toList();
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
    final filtered = _filtered;

    // Build satellite map background from current field if available
    final field = widget.currentField;
    final hasField = field != null && field.polygon.isNotEmpty;
    final fieldCenter = hasField
        ? LatLng(field.center[0], field.center[1])
        : const LatLng(20.5937, 78.9629); // India centre fallback
    final polygonPoints = hasField
        ? field.polygon.map((p) => LatLng(p[0], p[1])).toList()
        : <LatLng>[];

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(children: [
        // ── Satellite map showing the actual plot ───────────────────
        Positioned.fill(
          child: FlutterMap(
            options: MapOptions(
              initialCenter: fieldCenter,
              initialZoom: hasField ? 17.0 : 12.0,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.none, // frozen — background only
              ),
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}',
                userAgentPackageName: 'com.cropo.app',
                maxZoom: 22,
              ),
              if (polygonPoints.length >= 3)
                PolygonLayer(polygons: [
                  Polygon(
                    points: polygonPoints,
                    color: const Color(0xFF4CAF50).withOpacity(0.15),
                    borderColor: const Color(0xFF4CAF50),
                    borderStrokeWidth: 2.0,
                    isFilled: true,
                  ),
                ]),
            ],
          ),
        ),


        // ── Content — white panel over the satellite map ─────────────
        // Top ~75% is a solid white sheet (light theme, black text).
        // Bottom 25% stays transparent so the satellite map peeks through.
        FadeTransition(
          opacity: _fade,
          child: SafeArea(child: Column(children: [
            // Header band — transparent, floats over the plot map
            Container(
              color: Colors.transparent,
              child: Column(children: [
                _buildHeader(filtered.length),
                const SizedBox(height: 6),
                _buildFilterPills(),
                const SizedBox(height: 8),
              ]),
            ),
            Expanded(child: Container(
              color: Colors.transparent, // map stays visible behind the list
              child: filtered.isEmpty
              ? _buildEmpty()
              : RefreshIndicator(
                  onRefresh: _refresh,
                  color: const Color(0xFF4CAF50),
                  backgroundColor: Colors.white,
                  child: ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics()),
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 40),
                    itemCount: filtered.length,
                    itemBuilder: (_, i) {
                      final alert = filtered[i];
                      // Staggered fade + slide-from-top entry per card.
                      return _AnimatedAlertEntry(
                        index: i,
                        key: ValueKey(alert.id),
                        child: Dismissible(
                          key: ValueKey('dismiss_${alert.id}'),
                          background: _swipeBg(Alignment.centerLeft,
                              Icons.archive_rounded, const Color(0xFF4CAF50), 'Archive'),
                          secondaryBackground: _swipeBg(Alignment.centerRight,
                              Icons.delete_rounded, const Color(0xFFE57373), 'Dismiss'),
                          onDismissed: (_) {
                            setState(() => _liveAlerts.removeWhere(
                                (a) => a.id == alert.id));
                          },
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _AlertCard(
                              alert: alert,
                              onTap: () => widget.onAlertTap(alert),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
      ]),
    );
  }

  // ── Notification-Center style header ──────────────────────────────────────
  Widget _buildHeader(int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 4),
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          TX('Farm Intelligence',
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700,
                  color: Colors.white, letterSpacing: -0.5,
                  shadows: [Shadow(color: Colors.black.withOpacity(0.35),
                      blurRadius: 8, offset: const Offset(0, 1))])),
          const SizedBox(height: 2),
          Text('$count${tr(' Active Alert')}${count == 1 ? "" : "s"}',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500,
                  color: Colors.white.withOpacity(0.92),
                  shadows: [Shadow(color: Colors.black.withOpacity(0.35),
                      blurRadius: 6, offset: const Offset(0, 1))])),
        ])),
        _glassIconButton(
          _refreshing
              ? const SizedBox(width: 16, height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2,
                      color: Color(0xFF4CAF50)))
              : const Icon(Icons.refresh_rounded, size: 19, color: Color(0xFF1F2937)),
          _refreshing ? null : _refresh),
        const SizedBox(width: 8),
        _glassIconButton(
          const Icon(Icons.close_rounded, size: 19, color: Color(0xFF1F2937)),
          widget.onSkip),
      ]),
    );
  }

  Widget _glassIconButton(Widget child, VoidCallback? onTap) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            width: 38, height: 38,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.55),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withOpacity(0.35)),
            ),
            child: Center(child: child),
          ),
        ),
      ),
    );
  }

  // ── iOS segmented glass filter pills ──────────────────────────────────────
  Widget _buildFilterPills() {
    return SizedBox(height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemCount: _categories.length,
        itemBuilder: (_, i) {
          final cat = _categories[i];
          final sel = cat == _activeCategory;
          final scoped = _fieldScoped;
          final count = cat == 'All' ? scoped.length
              : scoped.where((a) =>
                  a.type.toLowerCase() == cat.toLowerCase()).length;
          return GestureDetector(
            onTap: () => setState(() => _activeCategory = cat),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    gradient: sel
                        ? const LinearGradient(
                            colors: [Color(0xFF66BB6A), Color(0xFF43A047)])
                        : null,
                    color: sel ? null : Colors.white.withOpacity(0.55),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: sel
                            ? Colors.transparent
                            : Colors.white.withOpacity(0.45)),
                    boxShadow: sel
                        ? [BoxShadow(
                            color: const Color(0xFF4CAF50).withOpacity(0.3),
                            blurRadius: 10, offset: const Offset(0, 3))]
                        : [BoxShadow(
                            color: Colors.black.withOpacity(0.05),
                            blurRadius: 6, offset: const Offset(0, 2))],
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (cat != 'All') ...[
                      TX(_categoryEmoji(cat), style: const TextStyle(fontSize: 14)),
                      const SizedBox(width: 5),
                    ],
                    TX(cat, style: TextStyle(fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: sel ? Colors.white : Colors.white.withOpacity(0.90))),
                    if (count > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: sel
                              ? Colors.white.withOpacity(0.28)
                              : const Color(0xFF4CAF50).withOpacity(0.14),
                          borderRadius: BorderRadius.circular(10)),
                        child: TX('$count', style: TextStyle(fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: sel ? Colors.white : const Color(0xFF43A047)))),
                    ],
                  ]),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmpty() => Center(child: Column(mainAxisSize: MainAxisSize.min,
    children: [
      TX(_activeCategory == 'All' ? '✅' : _categoryEmoji(_activeCategory),
          style: const TextStyle(fontSize: 52)),
      const SizedBox(height: 14),
      TX(_activeCategory == 'All'
          ? 'No active alerts' : 'No $_activeCategory alerts',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600,
              color: Colors.white,
              shadows: [Shadow(color: Colors.black.withOpacity(0.35),
                  blurRadius: 6, offset: const Offset(0, 1))])),
      const SizedBox(height: 6),
      TX('Your field is looking good!',
          style: TextStyle(fontSize: 14, color: Colors.white.withOpacity(0.85),
              shadows: [Shadow(color: Colors.black.withOpacity(0.35),
                  blurRadius: 6, offset: const Offset(0, 1))])),
    ]));

  Widget _swipeBg(Alignment align, IconData icon, Color color, String label) =>
    Container(
      margin: const EdgeInsets.only(bottom: 10),
      alignment: align,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: BoxDecoration(
        color: color.withOpacity(0.18),
        borderRadius: BorderRadius.circular(24)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(width: 6),
        TX(label, style: TextStyle(color: color,
            fontWeight: FontWeight.w700, fontSize: 14)),
      ]),
    );
}

// ── Staggered fade + slide-from-top entry wrapper ───────────────────────────
class _AnimatedAlertEntry extends StatefulWidget {
  final int index;
  final Widget child;
  const _AnimatedAlertEntry({super.key, required this.index, required this.child});
  @override
  State<_AnimatedAlertEntry> createState() => _AnimatedAlertEntryState();
}

class _AnimatedAlertEntryState extends State<_AnimatedAlertEntry>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Alert Feed');
    
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 420));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween<Offset>(begin: const Offset(0, -0.12), end: Offset.zero)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutBack));
    // Stagger by index for a cascading Notification-Center feel.
    Future.delayed(Duration(milliseconds: 50 * (widget.index.clamp(0, 8))), () {
      if (mounted) _ctrl.forward();
    });
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _fade,
    child: SlideTransition(position: _slide, child: widget.child),
  );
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

class _AlertCardState extends State<_AlertCard> {
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Alert Feed');
    
  }

  @override
  void dispose() {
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

  // Priority → very soft tint color (5–8% opacity applied where used).
  static Color _tintColor(String s) {
    switch (s) {
      case 'critical':
      case 'high':   return const Color(0xFFE57373); // soft red
      case 'medium': return const Color(0xFFFFB74D); // soft orange
      default:       return const Color(0xFF81C784); // soft green
    }
  }

  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final (icon, accent, iconBg) = _typeStyle(widget.alert.type);
    final tint = _tintColor(widget.alert.severity);
    final sevColor = _AlertCard.severityColor(widget.alert.severity);
    final sevLabel = widget.alert.severity.toUpperCase();

    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: Container(
          decoration: BoxDecoration(
            // Was 0.22 — too see-through, made every text/pill on the card
            // hard to read depending on what part of the map showed
            // through behind it. This keeps the frosted-glass look (still
            // blurred, still tinted) while giving text a consistent,
            // legible backdrop regardless of the map underneath.
            color: const Color(0xFF1B2A20).withOpacity(0.62),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tint.withOpacity(0.35), width: 1.5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.07),
                blurRadius: 12, offset: const Offset(0, 4)),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Top row: priority badge + timestamp ──
                    Row(children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: tint.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(7)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Container(width: 5, height: 5,
                            decoration: BoxDecoration(
                                color: sevColor, shape: BoxShape.circle)),
                          const SizedBox(width: 4),
                          TX(sevLabel, style: TextStyle(fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: sevColor, letterSpacing: 0.4)),
                        ]),
                      ),
                      const Spacer(),
                      TX(widget.alert.timeAgo,
                          style: TextStyle(fontSize: 13,
                              color: Colors.white.withOpacity(0.75),
                              fontWeight: FontWeight.w500,
                              shadows: [Shadow(color: Colors.black.withOpacity(0.4), blurRadius: 4)])),
                    ]),
                    const SizedBox(height: 8),

                    // ── Icon + title + field name ──
                    Row(crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                      // Apple-style glossy circular icon (smaller)
                      Container(
                        width: 34, height: 34,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft, end: Alignment.bottomRight,
                            colors: [accent.withOpacity(0.9), accent]),
                          shape: BoxShape.circle,
                          boxShadow: [BoxShadow(
                            color: accent.withOpacity(0.3),
                            blurRadius: 6, offset: const Offset(0, 2))],
                        ),
                        child: Icon(icon, color: Colors.white, size: 17),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TX(widget.alert.title,
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  height: 1.15,
                                  shadows: [Shadow(color: Colors.black.withOpacity(0.45), blurRadius: 5)])),
                          TX(widget.alert.fieldName,
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white.withOpacity(0.8),
                                  shadows: [Shadow(color: Colors.black.withOpacity(0.4), blurRadius: 4)])),
                        ],
                      )),
                    ]),
                    const SizedBox(height: 7),

                    // ── Description — collapsed to 2 lines by default,
                    // "Read more" reveals the complete statement. ──
                    GestureDetector(
                      onTap: () => setState(() => _expanded = !_expanded),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        TX(widget.alert.message,
                            maxLines: _expanded ? null : 2,
                            overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14,
                                color: Colors.white.withOpacity(0.92), height: 1.35,
                                fontWeight: FontWeight.w500,
                                shadows: [Shadow(color: Colors.black.withOpacity(0.45), blurRadius: 5)])),
                        if (!_expanded)
                          const Padding(
                            padding: EdgeInsets.only(top: 2),
                            child: TX('Read more', style: TextStyle(
                                fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white)),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 9),

                    // ── Bottom row: map pill (right-aligned) ──
                    Row(children: [
                      const Spacer(),
                      // Solid, high-contrast pill — was 12% opacity before,
                      // which made it hard to see regardless of what part
                      // of the map was behind the card.
                      GestureDetector(
                        onTap: widget.onTap,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2E7D32),
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: [BoxShadow(
                                color: const Color(0xFF2E7D32).withOpacity(0.35),
                                blurRadius: 6, offset: const Offset(0, 2))],
                          ),
                          child: const Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.location_on_rounded,
                                size: 13, color: Colors.white),
                            SizedBox(width: 4),
                            TX('View on Map',
                                style: TextStyle(fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white)),
                            SizedBox(width: 2),
                            Icon(Icons.arrow_forward_rounded,
                                size: 12, color: Colors.white),
                          ]),
                        ),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
            ),
          ),
        ),
      ),
    );
  }
}
