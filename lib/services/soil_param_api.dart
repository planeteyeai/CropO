import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/app_env.dart';
import 'api_response_cache.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  SOIL PARAMETER API  —  NPK & soil analysis
//
//  Endpoints used:
//    POST {plotLayerBaseUrl}/required-n/{plot_name}?end_date=YYYY-MM-DD
//      → soilN, soilP, soilK (Nitrogen, Phosphorus, Potassium in mg/kg)
//
//    POST {soilParamApiUrl}/analyze-npk/{plot_name}?...
//      → soil_statistics.phh2o (pH), cation_exchange_capacity (CEC),
//        organic_carbon_stock (OC)
//
//  Moisture is sourced from SoilMoistureApi (Railway plot-layer API).
// ═══════════════════════════════════════════════════════════════════════════

class SoilParamApi {
  /// NPK lives on the plot-layer Railway host (same as moisture / growth).
  static String get npkBaseUrl => AppEnv.plotLayerBaseUrl;

  static String get baseUrl => AppEnv.soilParamApiUrl;

  static void clearCache([String? plotName]) {
    if (plotName == null) {
      ApiResponseCache.invalidatePrefix('soil_param:');
      return;
    }
    final p = plotName.trim();
    ApiResponseCache.invalidateWhere((k) => k.contains(':plot:$p:'));
  }

  static String _npkCacheKey({
    required String plotName,
    String? plantationDate,
    String? endDate,
  }) {
    final today = DateTime.now().toString().split(' ')[0];
    final eDate = endDate ?? today;
    final p = plotName.trim();
    final pDate = plantationDate?.trim();
    return 'soil_param:npk:plot:$p:$eDate${pDate != null && pDate.isNotEmpty ? ':$pDate' : ''}';
  }

  static SoilNpkResult? peekNpk({
    required String plotName,
    String? plantationDate,
    String? endDate,
  }) =>
      ApiResponseCache.peek<SoilNpkResult>(_npkCacheKey(
        plotName: plotName,
        plantationDate: plantationDate,
        endDate: endDate,
      ));

  // ── POST /required-n/{plot_name} → N, P, K ─────────────────────────────
  static Future<SoilNpkResult> fetchNpk({
    required String plotName,
    String? plantationDate,
    String? endDate,
  }) async {
    final today = DateTime.now().toString().split(' ')[0];
    final eDate = endDate ?? today;
    final p = plotName.trim();
    if (p.isEmpty) {
      throw const SoilParamException('plot_name is empty');
    }
    final pDate = plantationDate?.trim();
    final cacheKey = _npkCacheKey(
      plotName: plotName,
      plantationDate: plantationDate,
      endDate: endDate,
    );

    return ApiResponseCache.getOrFetch(cacheKey, () async {
      final query = <String, String>{'end_date': eDate};
      if (pDate != null && pDate.isNotEmpty) {
        query['plantation_date'] = pDate;
      }

      final uri = Uri.parse('$npkBaseUrl/required-n/${Uri.encodeComponent(p)}')
          .replace(queryParameters: query);

      final r = await http
          .post(uri, headers: const {'accept': 'application/json'})
          .timeout(const Duration(seconds: 45));

      if (r.statusCode != 200) {
        throw SoilParamException(
          'HTTP ${r.statusCode}: ${r.body.length > 200 ? r.body.substring(0, 200) : r.body}',
        );
      }
      final j = jsonDecode(r.body);
      if (j is! Map<String, dynamic>) {
        throw const SoilParamException('Invalid JSON');
      }
      return SoilNpkResult.fromJson(j, requestedDate: eDate);
    });
  }

  // ── POST /analyze-npk/{plot_name} → pH, CEC, OC ───────────────────────
  // Response: { months: [{ date, phh2o, organic_carbon_stock, cation_exchange_capacity }, ...] }
  static Future<SoilAnalysisResult> fetchAnalysis({
    required String plotName,
    String? plantationDate,
    String? date,
    int feDaysBack = 30,
  }) async {
    final today = DateTime.now().toString().split(' ')[0];
    final aDate = date ?? today;
    final p = plotName.trim();
    if (p.isEmpty) {
      throw const SoilParamException('plot_name is empty');
    }
    final pDate = plantationDate?.trim();
    final cacheKey =
        'soil_param:analysis:plot:$p:${pDate ?? ''}:$aDate:$feDaysBack';

    return ApiResponseCache.getOrFetch(cacheKey, () async {
      final query = <String, String>{
        'date': aDate,
        'fe_days_back': feDaysBack.toString(),
      };
      if (pDate != null && pDate.isNotEmpty) {
        query['plantation_date'] = pDate;
      }

      final uri = Uri.parse(
        '$baseUrl/analyze-npk/${Uri.encodeComponent(p)}',
      ).replace(queryParameters: query);

      final r = await http
          .post(uri, headers: const {'accept': 'application/json'})
          .timeout(const Duration(seconds: 45));

      if (r.statusCode != 200) {
        throw SoilParamException(
          'HTTP ${r.statusCode}: ${r.body.length > 200 ? r.body.substring(0, 200) : r.body}',
        );
      }
      final j = jsonDecode(r.body);
      if (j is! Map<String, dynamic>) {
        throw const SoilParamException('Invalid JSON');
      }
      return SoilAnalysisResult.fromJson(j, requestedDate: aDate);
    });
  }
}

// ─────────────────────────────────────────────────────────────────────────
//  RESULT MODELS
// ─────────────────────────────────────────────────────────────────────────

/// From POST /required-n/{plot_name}
class SoilNpkResult {
  final String plotName;
  final String? plantationDate;
  final double soilN;  // Nitrogen mg/kg
  final double soilP;  // Phosphorus mg/kg
  final double soilK;  // Potassium mg/kg
  final double gndvi;
  final int    daysSincePlantation;
  final String? date;
  /// Last 3 month trend series (oldest → newest). Used for line charts.
  final List<double> nitrogenTrend;
  final List<double> phosphorusTrend;
  final List<double> potassiumTrend;
  final List<String> trendDates;

  const SoilNpkResult({
    required this.plotName,
    this.plantationDate,
    required this.soilN,
    required this.soilP,
    required this.soilK,
    required this.gndvi,
    required this.daysSincePlantation,
    this.date,
    this.nitrogenTrend = const [],
    this.phosphorusTrend = const [],
    this.potassiumTrend = const [],
    this.trendDates = const [],
  });

  factory SoilNpkResult.fromJson(
    Map<String, dynamic> j, {
    String? requestedDate,
  }) {
    final months = j['months'];
    if (months is List && months.isNotEmpty) {
      final trendRows = _pickLastNMonths(months, 3);
      final trendDates = trendRows.map((r) {
        final d = DateTime.tryParse(r['date']?.toString() ?? '');
        if (d == null) return r['date']?.toString() ?? '';
        const monthsName = [
          'Jan',
          'Feb',
          'Mar',
          'Apr',
          'May',
          'Jun',
          'Jul',
          'Aug',
          'Sep',
          'Oct',
          'Nov',
          'Dec'
        ];
        return '${monthsName[d.month - 1]} ${d.day}';
      }).toList();
      final nTrend = trendRows
          .map((r) => (r['soilN'] as num?)?.toDouble() ?? 0.0)
          .toList();
      final pTrend = trendRows
          .map((r) => (r['soilP'] as num?)?.toDouble() ?? 0.0)
          .toList();
      final kTrend = trendRows
          .map((r) => (r['soilK'] as num?)?.toDouble() ?? 0.0)
          .toList();

      final row = _pickMonthEntry(months, requestedDate);
      if (row != null) {
        return SoilNpkResult(
          plotName: (j['plot_name'] as String?)?.trim() ?? '',
          plantationDate: (j['plantation_date'] as String?)?.trim(),
          soilN: (row['soilN'] as num?)?.toDouble() ?? 0.0,
          soilP: (row['soilP'] as num?)?.toDouble() ?? 0.0,
          soilK: (row['soilK'] as num?)?.toDouble() ?? 0.0,
          gndvi: (row['gndvi'] as num?)?.toDouble() ?? 0.0,
          daysSincePlantation:
              (row['days_since_plantation'] as num?)?.toInt() ?? 0,
          date: row['date']?.toString() ?? requestedDate,
          nitrogenTrend: nTrend,
          phosphorusTrend: pTrend,
          potassiumTrend: kTrend,
          trendDates: trendDates,
        );
      }
    }

    // Backward-compat: older API responses that returned soilN/soilP/soilK
    // at the top-level.
    return SoilNpkResult(
      plotName: (j['plot_name'] as String?)?.trim() ?? '',
      plantationDate: (j['plantation_date'] as String?)?.trim(),
      soilN: (j['soilN'] as num?)?.toDouble() ?? 0.0,
      soilP: (j['soilP'] as num?)?.toDouble() ?? 0.0,
      soilK: (j['soilK'] as num?)?.toDouble() ?? 0.0,
      gndvi: (j['gndvi'] as num?)?.toDouble() ?? 0.0,
      daysSincePlantation: (j['days_since_plantation'] as num?)?.toInt() ??
          0,
      date: j['date']?.toString() ?? requestedDate,
      nitrogenTrend: const [],
      phosphorusTrend: const [],
      potassiumTrend: const [],
      trendDates: const [],
    );
  }

  /// Sort months by date ascending and return the last [n] entries.
  static List<Map<String, dynamic>> _pickLastNMonths(
    List months,
    int n,
  ) {
    final rows = <Map<String, dynamic>>[];
    for (final item in months) {
      if (item is Map<String, dynamic>) {
        rows.add(item);
      } else if (item is Map) {
        rows.add(Map<String, dynamic>.from(item));
      }
    }
    rows.sort((a, b) {
      final da = DateTime.tryParse(a['date']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final db = DateTime.tryParse(b['date']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return da.compareTo(db);
    });
    if (rows.length <= n) return rows;
    return rows.sublist(rows.length - n);
  }

  /// Pick the row for [requestedDate], else nearest earlier date, else first.
  static Map<String, dynamic>? _pickMonthEntry(
    List months,
    String? requestedDate,
  ) {
    final rows = <Map<String, dynamic>>[];
    for (final item in months) {
      if (item is Map<String, dynamic>) {
        rows.add(item);
      } else if (item is Map) {
        rows.add(Map<String, dynamic>.from(item));
      }
    }
    if (rows.isEmpty) return null;

    if (requestedDate != null && requestedDate.isNotEmpty) {
      for (final r in rows) {
        if (r['date']?.toString() == requestedDate) return r;
      }
      final req = DateTime.tryParse(requestedDate);
      if (req != null) {
        Map<String, dynamic>? best;
        DateTime? bestD;
        for (final r in rows) {
          final d = DateTime.tryParse(r['date']?.toString() ?? '');
          if (d == null || d.isAfter(req)) continue;
          if (bestD == null || d.isAfter(bestD)) {
            bestD = d;
            best = r;
          }
        }
        if (best != null) return best;
      }
    }

    return rows.first;
  }
}

/// From POST /analyze-npk/{plot_name}
class SoilAnalysisResult {
  final double ph;   // phh2o
  final double cec;  // cation_exchange_capacity
  final double oc;   // organic_carbon_stock
  final double potassium;
  final double phosphorus;
  final String plotName;
  final String date;
  /// Last 3 month trend series (oldest → newest). Used for line charts / tables.
  final List<double> phTrend;
  final List<double> cecTrend;
  final List<double> ocTrend;
  final List<String> trendDates;

  const SoilAnalysisResult({
    required this.ph,
    required this.cec,
    required this.oc,
    required this.potassium,
    required this.phosphorus,
    required this.plotName,
    required this.date,
    this.phTrend = const [],
    this.cecTrend = const [],
    this.ocTrend = const [],
    this.trendDates = const [],
  });

  factory SoilAnalysisResult.fromJson(
    Map<String, dynamic> j, {
    String? requestedDate,
  }) {
    final months = j['months'];
    if (months is List && months.isNotEmpty) {
      final trendRows = SoilNpkResult._pickLastNMonths(months, 3);
      final trendDates = trendRows.map((r) {
        final d = DateTime.tryParse(r['date']?.toString() ?? '');
        if (d == null) return r['date']?.toString() ?? '';
        const monthsName = [
          'Jan',
          'Feb',
          'Mar',
          'Apr',
          'May',
          'Jun',
          'Jul',
          'Aug',
          'Sep',
          'Oct',
          'Nov',
          'Dec'
        ];
        return '${monthsName[d.month - 1]} ${d.day}';
      }).toList();
      final phTrend = trendRows
          .map((r) => (r['phh2o'] as num?)?.toDouble() ?? 7.0)
          .toList();
      final cecTrend = trendRows
          .map((r) =>
              (r['cation_exchange_capacity'] as num?)?.toDouble() ?? 0.0)
          .toList();
      final ocTrend = trendRows
          .map((r) => (r['organic_carbon_stock'] as num?)?.toDouble() ?? 0.0)
          .toList();

      final row = _pickMonthEntry(months, requestedDate);
      if (row != null) {
        return SoilAnalysisResult(
          ph: (row['phh2o'] as num?)?.toDouble() ?? 7.0,
          cec: (row['cation_exchange_capacity'] as num?)?.toDouble() ?? 0.0,
          oc: (row['organic_carbon_stock'] as num?)?.toDouble() ?? 0.0,
          potassium: (row['potassium'] as num?)?.toDouble() ?? 0.0,
          phosphorus: (row['phosphorus'] as num?)?.toDouble() ?? 0.0,
          plotName: (j['plot_name'] as String?) ?? '',
          date: row['date']?.toString() ?? requestedDate ?? '',
          phTrend: phTrend,
          cecTrend: cecTrend,
          ocTrend: ocTrend,
          trendDates: trendDates,
        );
      }
    }

    final ss = j['soil_statistics'] as Map<String, dynamic>? ?? j;
    return SoilAnalysisResult(
      ph: (ss['phh2o'] as num?)?.toDouble()
          ?? (j['phh2o'] as num?)?.toDouble()
          ?? 7.0,
      cec: (ss['cation_exchange_capacity'] as num?)?.toDouble()
          ?? (j['cation_exchange_capacity'] as num?)?.toDouble()
          ?? 0.0,
      oc: (ss['organic_carbon_stock'] as num?)?.toDouble()
          ?? (j['organic_carbon_stock'] as num?)?.toDouble()
          ?? 0.0,
      potassium: (j['potassium'] as num?)?.toDouble() ?? 0.0,
      phosphorus: (j['phosphorus'] as num?)?.toDouble() ?? 0.0,
      plotName: (j['plot_name'] as String?) ?? '',
      date: (j['date'] as String?) ?? requestedDate ?? '',
      phTrend: const [],
      cecTrend: const [],
      ocTrend: const [],
      trendDates: const [],
    );
  }

  /// Pick the month row for [requestedDate], or nearest earlier date, else latest.
  static Map<String, dynamic>? _pickMonthEntry(
    List months,
    String? requestedDate,
  ) {
    final rows = <Map<String, dynamic>>[];
    for (final item in months) {
      if (item is Map<String, dynamic>) {
        rows.add(item);
      } else if (item is Map) {
        rows.add(Map<String, dynamic>.from(item));
      }
    }
    if (rows.isEmpty) return null;

    if (requestedDate != null && requestedDate.isNotEmpty) {
      for (final r in rows) {
        if (r['date']?.toString() == requestedDate) return r;
      }
      final req = DateTime.tryParse(requestedDate);
      if (req != null) {
        Map<String, dynamic>? best;
        DateTime? bestD;
        for (final r in rows) {
          final d = DateTime.tryParse(r['date']?.toString() ?? '');
          if (d == null || d.isAfter(req)) continue;
          if (bestD == null || d.isAfter(bestD)) {
            bestD = d;
            best = r;
          }
        }
        if (best != null) return best;
      }
    }
    return rows.first;
  }
}

class SoilParamException implements Exception {
  final String message;
  const SoilParamException(this.message);
  @override String toString() => message;
}
