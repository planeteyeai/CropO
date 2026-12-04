import 'dart:math' as math;
import 'package:flutter/material.dart';

class AppColors {
  static const primary = Color(0xFF2E7D32);
  static const secondary = Color(0xFF5D4037);
  static const accent = Color(0xFFA4C639);
  static const background = Color(0xFFFAF9F6);
  static const water = Color(0xFF0288D1);
  static const alert = Color(0xFFD32F2F);
  static const warning = Color(0xFFFBC02D);
  static const cardWhite = Colors.white;
  static const textDark = Color(0xFF292524);
  static const textMedium = Color(0xFF44403C);
  static const textLight = Color(0xFF6B7280);
  static const borderLight = Color(0xFFF5F5F4);
  static const greenLight = Color(0xFFE8F5E9);
  static const darkBg = Color(0xFF0A0A0A);

  static const statusVeryLow = Color(0xFFEF4444);
  static const statusLow = Color(0xFFF59E0B);
  static const statusMedium = Color(0xFFFACC15);
  static const statusOptimal = Color(0xFF15803D);
  static const statusVeryHigh = Color(0xFF2DD4BF);
}

class AppTheme {
  static ThemeData get theme => ThemeData(
        fontFamily: 'sans-serif',
        scaffoldBackgroundColor: AppColors.background,
        colorScheme: const ColorScheme.light(primary: AppColors.primary),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: const BorderSide(color: AppColors.borderLight, width: 2),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: const BorderSide(color: AppColors.borderLight, width: 2),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: const BorderSide(color: AppColors.primary, width: 2),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        ),
      );
}

// ─── Plot area — same equirectangular + shoelace as Measure → Area ─────────
// Web Mercator (EPSG:3857) was used earlier and overstated acres at Indian
// latitudes. Measure tool uses local metres via cos(refLat)*111319.5; that
// matches field checks, so plot registration / My Lands use it too.
class AreaMetrics {
  final double sqm;
  final double hectares;
  final double acres;
  const AreaMetrics({required this.sqm, required this.hectares, required this.acres});

  /// Friendly display string — picks the most readable unit automatically.
  String get displayLabel {
    if (acres >= 0.1) return '${acres.toStringAsFixed(2)} Ac';
    return '${sqm.toStringAsFixed(0)} m²';
  }

  String get fullLabel {
    if (sqm < 100) return '${sqm.toStringAsFixed(1)} m²';
    return '${sqm.toStringAsFixed(0)} m²  ·  ${acres.toStringAsFixed(3)} acres  ·  ${hectares.toStringAsFixed(3)} ha';
  }
}

class PlotAreaCalculator {
  static const double _sqmPerAcre = 4046.86; // same constant as measure_screen
  static const double _mPerDegLat = 111319.5;

  /// Suggested row × plant spacing (metres) for common crops.
  static (double rowM, double plantM) suggestedSpacingM(String crop) {
    final s = crop.toLowerCase();
    // Values mirror add_plot_screen presets (stored there in feet).
    const feet = <String, (double, double)>{
      'wheat': (0.7, 0.3),
      'rice': (0.8, 0.5),
      'corn': (2.5, 0.8),
      'maize': (2.5, 0.8),
      'cotton': (3.0, 2.0),
      'soybean': (1.5, 0.2),
      'sugarcane': (3.0, 2.0),
      'potato': (2.0, 1.0),
      'onion': (0.5, 0.3),
      'tomato': (2.0, 1.5),
      'cabbage': (2.0, 1.5),
      'cauliflower': (2.0, 1.6),
      'sunflower': (3.0, 1.0),
      'mustard': (1.0, 0.3),
      'chickpea': (1.0, 0.3),
      'groundnut': (1.0, 0.3),
      'sesame': (1.0, 0.3),
      'marigold': (1.5, 1.0),
      'grape': (10.0, 3.3),
    };
    for (final e in feet.entries) {
      if (s.contains(e.key)) {
        return (e.value.$1 * 0.3048, e.value.$2 * 0.3048);
      }
    }
    return (1.0 * 0.3048, 0.5 * 0.3048);
  }

  /// Calculates the area of a polygon defined by [points] (list of [lat, lng]).
  /// Same projection as Measure → Area tool.
  static AreaMetrics? calculate(List<List<double>> points) {
    if (points.length < 3) return null;

    final refLat = points.first[0] * math.pi / 180.0;
    final xs = points.map((p) => p[1] * math.cos(refLat) * _mPerDegLat).toList();
    final ys = points.map((p) => p[0] * _mPerDegLat).toList();

    double area = 0.0;
    final n = xs.length;
    for (int i = 0; i < n; i++) {
      final j = (i + 1) % n;
      area += xs[i] * ys[j];
      area -= xs[j] * ys[i];
    }
    final sqm = area.abs() / 2.0;
    return AreaMetrics(
      sqm: sqm,
      hectares: sqm / 10000.0,
      acres: sqm / _sqmPerAcre,
    );
  }

  /// Overload that accepts List<LatLng> from flutter_map / latlong2.
  static AreaMetrics? calculateFromLatLng(List<dynamic> latLngPoints) {
    try {
      final pts = latLngPoints.map<List<double>>((p) =>
          [(p as dynamic).latitude as double, (p as dynamic).longitude as double]
      ).toList();
      return calculate(pts);
    } catch (_) {
      return null;
    }
  }

  /// Build area metrics from water-uptake / water-remain `area_m2` when the
  /// polygon is missing but the API already measured the plot.
  static AreaMetrics? fromAreaM2(double areaM2) {
    if (areaM2 <= 0) return null;
    return AreaMetrics(
      sqm: areaM2,
      hectares: areaM2 / 10000.0,
      acres: areaM2 / _sqmPerAcre,
    );
  }
}

// Mock data
class MockData {
  static const soilData = SoilData(
    ph: 7.30,
    nitrogen: 164.56,
    phosphorus: 54.31,
    potassium: 110.26,
    moisture: 45,
    cec: 37.47,
    oc: 11.20,
    bd: 1.57,
    fe: 22.52,
    soc: 8.4,
  );

  static const historicalData = [
    {'date': 'Feb 26', 'moisture': 42.0, 'nitrogen': 158.0},
    {'date': 'Feb 27', 'moisture': 40.0, 'nitrogen': 155.0},
    {'date': 'Feb 28', 'moisture': 38.0, 'nitrogen': 152.0},
    {'date': 'Mar 01', 'moisture': 45.0, 'nitrogen': 168.0},
    {'date': 'Mar 02', 'moisture': 44.0, 'nitrogen': 166.0},
    {'date': 'Mar 03', 'moisture': 45.0, 'nitrogen': 164.0},
  ];

  static const marketPrices = [
    {'crop': 'Wheat', 'price': '₹2,125', 'change': '+1.2%', 'trend': 'up', 'emoji': '🌾'},
    {'crop': 'Corn', 'price': '₹1,850', 'change': '-0.5%', 'trend': 'down', 'emoji': '🌽'},
    {'crop': 'Rice', 'price': '₹3,400', 'change': '+2.1%', 'trend': 'up', 'emoji': '🍚'},
    {'crop': 'Soybean', 'price': '₹4,200', 'change': '+0.8%', 'trend': 'up', 'emoji': '🌱'},
  ];
}

class SoilData {
  final double ph;
  final double nitrogen;
  final double phosphorus;
  final double potassium;
  final double moisture;
  final double cec;
  final double oc;
  final double bd;
  final double fe;
  final double soc;

  const SoilData({
    required this.ph,
    required this.nitrogen,
    required this.phosphorus,
    required this.potassium,
    required this.moisture,
    required this.cec,
    required this.oc,
    required this.bd,
    required this.fe,
    required this.soc,
  });

  Map<String, double> toMap() => {
    'PH': ph, 'NITROGEN': nitrogen, 'PHOSPHORUS': phosphorus,
    'POTASSIUM': potassium, 'CEC': cec, 'OC': oc,
  };
}

class FieldModel {
  final String id;
  final String name;
  /// Railway analysis APIs (`?plot_name=`) — must match the plot row for this login.
  /// Filled from GET plots: `plot_name` → `field_id` → `name` → `id`.
  final String plotNameForAnalysis;
  final List<double> center;
  final SoilData soilData;
  final String crop;
  /// True only when the backend actually returned crop data for this
  /// plot. `crop` itself defaults to a display placeholder ('Crop') when
  /// there's no real data, so this flag exists specifically to
  /// distinguish "no crop registered yet" from "crop name happens to be
  /// generic" — used to skip the crop animation for empty plots without
  /// having to guess from the string value.
  final bool hasCrop;
  final String? cropVariety;
  /// Backend crop record ID used by crop-specific update endpoints.
  final String? cropId;
  final String? plantationDate;
  /// Grapes-specific season-anchor dates (null for every other crop).
  /// For an established vine, `plantationDate` can be years stale, but
  /// the stage calendar needs to anchor to the most recent pruning —
  /// these are what the /grapes_stages API actually needs for an
  /// accurate "current stage", not just plantationDate.
  final String? foundationPruningDate;
  final String? fruitPruningDate;
  final String? irrigationType;
  final String area;
  final String stage;
  final List<List<double>> polygon;
  /// Farmer-entered spacing in metres (0 = use crop default)
  final double rowSpacingM;
  final double plantSpacingM;
  /// Place name captured once at registration time (village/area/district,
  /// from the map's location search or a one-time reverse-geocode of where
  /// the plot was drawn) — shown in My Lands instead of re-resolving the
  /// address from lat/lng on every view. Null for plots registered before
  /// this field existed; those screens fall back to live reverse-geocoding.
  final String? location;

  FieldModel({
    required this.id,
    required this.name,
    required this.plotNameForAnalysis,
    required this.center,
    required this.soilData,
    required this.crop,
    this.hasCrop = true,
    this.cropVariety,
    this.cropId,
    this.plantationDate,
    this.foundationPruningDate,
    this.fruitPruningDate,
    this.irrigationType,
    required this.area,
    required this.stage,
    required this.polygon,
    this.rowSpacingM   = 0.0,
    this.plantSpacingM = 0.0,
    this.location,
  });

  FieldModel copyWith({
    String? name,
    String? plotNameForAnalysis,
    List<double>? center,
    List<List<double>>? polygon,
    double? rowSpacingM,
    double? plantSpacingM,
    String? foundationPruningDate,
    bool updateFoundationPruningDate = false,
    String? fruitPruningDate,
    bool updateFruitPruningDate = false,
  }) =>
      FieldModel(
    id: id,
    name: name ?? this.name,
    plotNameForAnalysis: plotNameForAnalysis ?? this.plotNameForAnalysis,
    center: center ?? this.center,
    soilData: soilData,
    crop: crop,
    hasCrop: hasCrop,
    cropVariety: cropVariety,
    cropId: cropId,
    plantationDate: plantationDate,
    foundationPruningDate: updateFoundationPruningDate
        ? foundationPruningDate
        : this.foundationPruningDate,
    fruitPruningDate: updateFruitPruningDate
        ? fruitPruningDate
        : this.fruitPruningDate,
    irrigationType: irrigationType,
    area: area,
    stage: stage,
    polygon: polygon ?? this.polygon,
    rowSpacingM:   rowSpacingM   ?? this.rowSpacingM,
    plantSpacingM: plantSpacingM ?? this.plantSpacingM,
    location: location,
  );

  FieldModel copyWithSoilData(SoilData newSoilData) => FieldModel(
    id: id,
    name: name,
    plotNameForAnalysis: plotNameForAnalysis,
    center: center,
    soilData: newSoilData,
    crop: crop,
    hasCrop: hasCrop,
    cropVariety: cropVariety,
    cropId: cropId,
    plantationDate: plantationDate,
    foundationPruningDate: foundationPruningDate,
    fruitPruningDate: fruitPruningDate,
    irrigationType: irrigationType,
    area: area,
    stage: stage,
    polygon: polygon,
    rowSpacingM:   rowSpacingM,
    plantSpacingM: plantSpacingM,
    location: location,
  );
}

/// Crop fields parsed out of one raw plot JSON map (same shape as returned
/// by GET /api/farmers/plots/ — a `crops` array, or a flat/legacy shape).
/// Pulled out as its own parser (same extraction logic main.dart's
/// `_plotToField` uses) so any screen that needs the CURRENT backend
/// values for a plot's crop — not whatever a possibly-stale local
/// FieldModel happens to be holding — can re-parse a fresh plot fetch
/// without duplicating this logic.
class CropDetailsFromPlot {
  final String crop;
  final String? cropVariety;
  final String? cropId;
  final String? plantationDate;
  final String? foundationPruningDate;
  final String? fruitPruningDate;
  final String? irrigationType;

  const CropDetailsFromPlot({
    required this.crop,
    this.cropVariety,
    this.cropId,
    this.plantationDate,
    this.foundationPruningDate,
    this.fruitPruningDate,
    this.irrigationType,
  });

  static CropDetailsFromPlot parse(Map<String, dynamic> p) {
    Map<String, dynamic>? cropDetails = p['crop_details'] as Map<String, dynamic>?;

    if (cropDetails == null && p['crops'] is List) {
      final cropsList = p['crops'] as List;
      if (cropsList.isNotEmpty) {
        final firstCrop = cropsList.first as Map<String, dynamic>;
        cropDetails = {
          'crop_type':       firstCrop['crop_type_name'] ?? firstCrop['crop_type'],
          'crop_variety':    firstCrop['crop_variety_name'] ?? firstCrop['crop_variety'],
          'crop_id':         firstCrop['crop_id'] ?? firstCrop['farmer_crop_id'] ?? firstCrop['id'],
          'plantation_date': firstCrop['plantation_date'],
          'foundation_pruning_date': firstCrop['foundation_pruning_date'],
          'fruit_pruning_date':      firstCrop['fruit_pruning_date'],
          'irrigation_type': firstCrop['irrigation_type_name'] ?? firstCrop['irrigation_type'],
        };
      }
    }

    final rawCropType = cropDetails?['crop_type_name'] ??
        cropDetails?['crop_type'] ??
        p['crop_type_name'] ??
        p['crop_type'] ??
        p['crop'];

    final cropList = p['crops'];
    final firstCrop = cropList is List && cropList.isNotEmpty && cropList.first is Map
        ? Map<String, dynamic>.from(cropList.first as Map)
        : null;

    return CropDetailsFromPlot(
      crop: (rawCropType ?? '').toString(),
      cropVariety: (cropDetails?['crop_variety_name'] ??
              cropDetails?['crop_variety'] ??
              p['crop_variety_name'] ??
              p['crop_variety'] ??
              p['variety'])
          ?.toString(),
      cropId: (cropDetails?['crop_id'] ??
              cropDetails?['farmer_crop_id'] ??
              cropDetails?['id'] ??
              p['crop_id'] ??
              p['farmer_crop_id'] ??
              firstCrop?['crop_id'] ??
              firstCrop?['farmer_crop_id'] ??
              firstCrop?['id'])
          ?.toString(),
      plantationDate: (cropDetails?['plantation_date'] ?? p['plantation_date'])?.toString(),
      foundationPruningDate:
          (cropDetails?['foundation_pruning_date'] ?? p['foundation_pruning_date'])?.toString(),
      fruitPruningDate:
          (cropDetails?['fruit_pruning_date'] ?? p['fruit_pruning_date'])?.toString(),
      irrigationType: (cropDetails?['irrigation_type_name'] ??
              cropDetails?['irrigation_type'] ??
              p['irrigation_type'])
          ?.toString(),
    );
  }
}

class AlertModel {
  final String id;
  final String fieldId;
  final String fieldName;
  final String type;      // pest | water | soil | growth | weather | harvest | market
  final String message;
  final String time;
  final String severity;  // low | medium | high
  final double? hotspotLat;  // zoom-to point on polygon
  final double? hotspotLng;
  final double? zoomLevel;   // how far to zoom in
  final String? tileUrl;     // layer tile for context
  final String? panelTarget; // which analysis panel to open

  const AlertModel({
    required this.id,
    required this.fieldId,
    this.fieldName = '',
    required this.type,
    required this.message,
    required this.time,
    required this.severity,
    this.hotspotLat,
    this.hotspotLng,
    this.zoomLevel,
    this.tileUrl,
    this.panelTarget,
  });

  Map<String, dynamic> toJson() => {
    'id': id, 'fieldId': fieldId, 'fieldName': fieldName,
    'type': type, 'message': message, 'time': time, 'severity': severity,
    'hotspotLat': hotspotLat, 'hotspotLng': hotspotLng, 'zoomLevel': zoomLevel,
    'tileUrl': tileUrl, 'panelTarget': panelTarget,
  };

  factory AlertModel.fromJson(Map<String, dynamic> j) => AlertModel(
    id: j['id'] ?? '', fieldId: j['fieldId'] ?? '',
    fieldName: j['fieldName'] ?? '',
    type: j['type'] ?? '', message: j['message'] ?? '',
    time: j['time'] ?? '', severity: j['severity'] ?? 'low',
    hotspotLat: (j['hotspotLat'] as num?)?.toDouble(),
    hotspotLng: (j['hotspotLng'] as num?)?.toDouble(),
    zoomLevel: (j['zoomLevel'] as num?)?.toDouble(),
    tileUrl: j['tileUrl'], panelTarget: j['panelTarget'],
  );
}

enum ActivePanel { none, insights, soil, soilMoisture, waterUptake, pestRisk, chat, scan, lands, market, grapeCount }

final defaultField = FieldModel(
  id: 'field-1',
  name: 'North Wheat Field',
  plotNameForAnalysis: 'North Wheat Field',
  center: [20.5937, 78.9629],
  polygon: [
    [20.5960, 78.9600],
    [20.5960, 78.9660],
    [20.5910, 78.9660],
    [20.5910, 78.9600],
    [20.5960, 78.9600],
  ],
  soilData: MockData.soilData,
  crop: 'Wheat',
  cropVariety: 'Kalyansona',
  plantationDate: '2026-03-04',
  irrigationType: 'Drip Irrigation',
  area: '12.5 Acres',
  stage: 'Tillering (40%)',
);

final defaultAlerts = [
  const AlertModel(id: '1', fieldId: 'field-1', type: 'pest', message: 'Aphid risk high in Zone 3', time: '10m ago', severity: 'high'),
  const AlertModel(id: '2', fieldId: 'field-1', type: 'irrigation', message: 'Soil moisture low (32%)', time: '1h ago', severity: 'medium'),
  const AlertModel(id: '3', fieldId: 'field-1', type: 'weather', message: 'Light rain expected at 4 PM', time: '2h ago', severity: 'low'),
];
