import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'package:http/http.dart' as http;
import '../config/app_env.dart';
import '../constants/app_constants.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  WATER REMAIN API
//
//  POST https://cropoappapis.up.railway.app/water-remain-per-day
//
//  Multipart form-data:
//    kml_file    — KML generated from the field polygon (required)
//    crop_name   — e.g. "grapes" (query param)
//    start_date  — YYYY-MM-DD  (query param)
//    end_date    — YYYY-MM-DD  (query param)
//    sand_pct    — from SoilData (optional query param)
//    silt_pct    — from SoilData (optional query param)
//    clay_pct    — from SoilData (optional query param)
//
//  Response: JSON with plot summary + time_series array of daily entries,
//  each with 24 hourly_steps showing ETo loss and running water balance.
// ═══════════════════════════════════════════════════════════════════════════

class WaterBalanceApi {
  static String get _base => AppEnv.plotLayerBaseUrl;

  // ── Build a minimal KML from the field polygon ──────────────────────────
  static String _polygonToKml(List<List<double>> polygon, String name) {
    final coords = polygon
        .map((p) => '${p[1]},${p[0]},0')  // KML is lng,lat,alt
        .join('\n              ');
    // Close the ring if needed
    final first = polygon.first;
    final last  = polygon.last;
    final closed = (first[0] == last[0] && first[1] == last[1])
        ? ''
        : '\n              ${first[1]},${first[0]},0';
    return '''<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
  <Placemark>
    <name>$name</name>
    <Polygon>
      <outerBoundaryIs>
        <LinearRing>
          <coordinates>
              $coords$closed
          </coordinates>
        </LinearRing>
      </outerBoundaryIs>
    </Polygon>
  </Placemark>
</kml>''';
  }

  /// Fetch a 30-day water balance ending today for [field].
  ///
  /// Derives start/end dates automatically:
  ///   end_date   = today
  ///   start_date = 30 days ago  (or plantation date if more recent)
  static Future<WaterRemainResult> fetch(FieldModel field) async {
    if (field.polygon.isEmpty) {
      throw const WaterRemainException('Field has no polygon');
    }

    final now       = DateTime.now();
    final endDate   = _fmt(now);
    final startDate = _fmt(now.subtract(const Duration(days: 29)));

    final kml     = _polygonToKml(field.polygon, field.plotNameForAnalysis);
    final kmlBytes = utf8.encode(kml);

    // Build URL with query params
    final params = <String, String>{
      'crop_name':  field.crop,
      'start_date': startDate,
      'end_date':   endDate,
    };

    final uri = Uri.parse('$_base/water-remain-per-day')
        .replace(queryParameters: params);

    dev.log('► POST /water-remain-per-day  crop=${field.crop}  $startDate→$endDate');

    final req = http.MultipartRequest('POST', uri)
      ..headers['Accept'] = 'application/json'
      ..files.add(http.MultipartFile.fromBytes(
        'kml_file',
        kmlBytes,
        filename: '${field.plotNameForAnalysis}.kml',
      ));

    final streamed = await req.send().timeout(const Duration(seconds: 60));
    final body     = await streamed.stream.bytesToString();

    if (streamed.statusCode != 200) {
      throw WaterRemainException(
          'API ${streamed.statusCode}: ${body.substring(0, body.length.clamp(0, 300))}');
    }

    final json = jsonDecode(body) as Map<String, dynamic>;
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
