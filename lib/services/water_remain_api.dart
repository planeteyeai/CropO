import 'dart:convert';
import 'dart:developer' as dev;
import 'package:http/http.dart' as http;
import '../config/app_env.dart';
import 'api_response_cache.dart';
import '../constants/app_constants.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  WATER REMAIN API
//
//  GET https://cropoappapis.up.railway.app/water-remain-per-day
//
//  Query params:
//    crop_name   — e.g. "grapes"
//    start_date  — YYYY-MM-DD
//    end_date    — YYYY-MM-DD
//    lat         — field centroid latitude
//    lon         — field centroid longitude
//
//  Response: JSON with plot summary + time_series array of daily entries.
// ═══════════════════════════════════════════════════════════════════════════

class WaterBalanceApi {
  static String get _base => AppEnv.plotLayerBaseUrl;

  /// Fetch a 30-day water balance ending today for [field].
  ///
  /// Derives start/end dates automatically:
  ///   end_date   = today
  ///   start_date = 30 days ago  (or plantation date if more recent)
  ///
  /// Cached for the rest of the day (a 30-day range genuinely only
  /// changes once a day, since "today" moving forward is the only thing
  /// that shifts the window) — previously this hit the network on every
  /// single mount of the water balance chart with no caching at all,
  /// which is why it was slow every time rather than just the first time.
  static Future<WaterRemainResult> fetch(FieldModel field, {bool forceRefresh = false}) async {
    if (field.polygon.isEmpty) {
      throw const WaterRemainException('Field has no polygon');
    }
    final cacheKey = 'water_balance:${field.plotNameForAnalysis}:${_fmt(DateTime.now())}';
    return ApiResponseCache.getOrFetch(
      cacheKey,
      () => _fetchUncached(field),
      force: forceRefresh,
    );
  }

  static Future<WaterRemainResult> _fetchUncached(FieldModel field) async {
    final now       = DateTime.now();
    final endDate   = _fmt(now);
    final startDate = _fmt(now.subtract(const Duration(days: 29)));

    // Centroid of the field polygon
    final lats = field.polygon.map((p) => p[0]);
    final lngs = field.polygon.map((p) => p[1]);
    final lat  = lats.reduce((a, b) => a + b) / field.polygon.length;
    final lon  = lngs.reduce((a, b) => a + b) / field.polygon.length;

    final params = <String, String>{
      'crop_name':  field.crop,
      'plot_name':  field.plotNameForAnalysis,
      'start_date': startDate,
      'end_date':   endDate,
      'lat':        lat.toStringAsFixed(6),
      'lon':        lon.toStringAsFixed(6),
    };

    final uri = Uri.parse('$_base/water-remain-per-day')
        .replace(queryParameters: params);

    dev.log('► GET /water-remain-per-day  crop=${field.crop}  $startDate→$endDate  lat=$lat lon=$lon');

    final response = await http
        .get(uri, headers: {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 60));

    final body = response.body;

    if (response.statusCode != 200) {
      throw WaterRemainException(
          'API ${response.statusCode}: ${body.substring(0, body.length.clamp(0, 300))}');
    }

    final json = jsonDecode(body) as Map<String, dynamic>;
    dev.log('◄ /water-remain-per-day response: '
        'total_water_remain_liters=${json['total_water_remain_liters']}, '
        'total_eto_loss_liters=${json['total_eto_loss_liters']}, '
        'total_water_volume_liters=${json['total_water_volume_liters']}, '
        'days=${(json['time_series'] as List?)?.length ?? 0}');
    if ((json['time_series'] as List?)?.isNotEmpty == true) {
      final lastDay = (json['time_series'] as List).last as Map<String, dynamic>;
      dev.log('◄ last day raw entry: $lastDay');
    }
    return WaterRemainResult.fromJson(json);
  }

  static String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
}

// ── Data models ─────────────────────────────────────────────────────────────

class WaterRemainException implements Exception {
  final String message;
  const WaterRemainException(this.message);
  @override String toString() => 'WaterRemainException: $message';
}

class WaterRemainResult {
  final String  plotName;
  final String  cropName;
  final String  startDate;
  final String  endDate;
  final double  areaM2;
  final double  totalWaterVolumeM3;
  final double  totalWaterVolumeLiters;
  final double  totalEtoLossLiters;
  final double  totalWaterRemainLiters;
  final double  totalWaterRemainM3;
  final Map<String, dynamic> ndmiStats;
  final List<WaterDayEntry>  timeSeries;

  const WaterRemainResult({
    required this.plotName,
    required this.cropName,
    required this.startDate,
    required this.endDate,
    required this.areaM2,
    required this.totalWaterVolumeM3,
    required this.totalWaterVolumeLiters,
    required this.totalEtoLossLiters,
    required this.totalWaterRemainLiters,
    required this.totalWaterRemainM3,
    required this.ndmiStats,
    required this.timeSeries,
  });

  /// Latest day in the time series.
  WaterDayEntry? get latest => timeSeries.isNotEmpty ? timeSeries.last : null;

  /// Today's (or most recent) water remaining in liters.
  double get currentWaterRemainLiters =>
      latest?.waterRemainLiters ?? totalWaterRemainLiters;

  /// 0..1 score for the irrigation card (1 = full, 0 = critically low).
  /// Uses a ±300 mm (root zone) window converted to liters.
  double get irrigationScore {
    final areaM2v = areaM2 > 0 ? areaM2 : 5000;
    final maxL    = areaM2v * 0.3 * 1000; // 300 mm root zone
    final remain  = currentWaterRemainLiters;
    return (remain / maxL).clamp(0.0, 1.0);
  }

  /// Most recent NDMI value across all days that have one.
  double? get latestNdmi {
    for (final d in timeSeries.reversed) {
      if (d.ndmi != null) return d.ndmi;
    }
    return null;
  }

  factory WaterRemainResult.fromJson(Map<String, dynamic> j) {
    final ts = j['time_series'] as List? ?? [];
    return WaterRemainResult(
      plotName:               j['plot_name']?.toString() ?? '',
      cropName:               j['crop_name']?.toString() ?? '',
      startDate:              j['start_date']?.toString() ?? '',
      endDate:                j['end_date']?.toString()   ?? '',
      areaM2:                 (j['area_m2'] as num?)?.toDouble() ?? 0,
      totalWaterVolumeM3:     (j['total_water_volume_m3'] as num?)?.toDouble() ?? 0,
      totalWaterVolumeLiters: (j['total_water_volume_liters'] as num?)?.toDouble() ?? 0,
      totalEtoLossLiters:     (j['total_eto_loss_liters'] as num?)?.toDouble() ?? 0,
      totalWaterRemainLiters: (j['total_water_remain_liters'] as num?)?.toDouble() ?? 0,
      totalWaterRemainM3:     (j['total_water_remain_m3'] as num?)?.toDouble() ?? 0,
      ndmiStats:              (j['ndmi_stats'] as Map<String, dynamic>?) ?? {},
      timeSeries:             ts.map((e) => WaterDayEntry.fromJson(
                                  e as Map<String, dynamic>)).toList(),
    );
  }
}

class WaterDayEntry {
  final String  date;
  final double  waterVolumeM3;
  final double  waterVolumeLiters;
  final double  etoSumMm;
  final double  etoLossLiters;
  final double  waterRemainLiters;
  final double  waterRemainM3;
  final String  waterVolumeSource;
  final double? ndmi;
  final bool    hasNdmiImage;
  final List<WaterHourStep> hourlySteps;
  // Extra daily summary fields from API
  final double  totalWaterEvaporation;
  final double  totalWaterRemainDay;
  final double  averageEtoMm;

  const WaterDayEntry({
    required this.date,
    required this.waterVolumeM3,
    required this.waterVolumeLiters,
    required this.etoSumMm,
    required this.etoLossLiters,
    required this.waterRemainLiters,
    required this.waterRemainM3,
    required this.waterVolumeSource,
    this.ndmi,
    required this.hasNdmiImage,
    required this.hourlySteps,
    this.totalWaterEvaporation = 0,
    this.totalWaterRemainDay   = 0,
    this.averageEtoMm          = 0,
  });

  /// Friendly short date label (e.g. "May 3").
  String get shortDate {
    try {
      final dt = DateTime.parse(date);
      const months = ['Jan','Feb','Mar','Apr','May','Jun',
                      'Jul','Aug','Sep','Oct','Nov','Dec'];
      return '${months[dt.month - 1]} ${dt.day}';
    } catch (_) { return date; }
  }

  factory WaterDayEntry.fromJson(Map<String, dynamic> j) {
    final steps = j['hourly_steps'] as List? ?? [];
    return WaterDayEntry(
      date:               j['date']?.toString() ?? '',
      waterVolumeM3:      (j['water_volume_m3'] as num?)?.toDouble() ?? 0,
      waterVolumeLiters:  (j['water_volume_liters'] as num?)?.toDouble() ?? 0,
      etoSumMm:           (j['eto_sum_mm'] as num?)?.toDouble() ?? 0,
      etoLossLiters:      (j['eto_loss_liters'] as num?)?.toDouble() ?? 0,
      waterRemainLiters:  (j['water_remain_liters'] as num?)?.toDouble() ?? 0,
      waterRemainM3:      (j['water_remain_m3'] as num?)?.toDouble() ?? 0,
      waterVolumeSource:  j['water_volume_source']?.toString() ?? '',
      ndmi:               (j['ndmi'] as num?)?.toDouble(),
      hasNdmiImage:       j['has_ndmi_image'] == true,
      hourlySteps:        steps.map((e) => WaterHourStep.fromJson(
                              e as Map<String, dynamic>)).toList(),
      totalWaterEvaporation: (j['total_water_evaporation'] as num?)?.toDouble() ?? 0,
      totalWaterRemainDay:   (j['total_water_remain_a_day'] as num?)?.toDouble() ?? 0,
      averageEtoMm:          (j['average_eto_mm'] as num?)?.toDouble() ?? 0,
    );
  }
}

class WaterHourStep {
  final double etoMm;
  final double hourLossLiters;
  final double waterVolumeBeforeLiters;
  final double waterVolumeAfterLiters;

  const WaterHourStep({
    required this.etoMm,
    required this.hourLossLiters,
    required this.waterVolumeBeforeLiters,
    required this.waterVolumeAfterLiters,
  });

  factory WaterHourStep.fromJson(Map<String, dynamic> j) => WaterHourStep(
    etoMm:                    (j['eto_mm'] as num?)?.toDouble() ?? 0,
    hourLossLiters:           (j['hour_loss_liters'] as num?)?.toDouble() ?? 0,
    waterVolumeBeforeLiters:  (j['water_volume_before_liters'] as num?)?.toDouble() ?? 0,
    waterVolumeAfterLiters:   (j['water_volume_after_liters'] as num?)?.toDouble() ?? 0,
  );
}
