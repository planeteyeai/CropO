import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'package:http/http.dart' as http;

import '../config/app_env.dart';
import 'api_response_cache.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  GRAPES GROWTH-STAGE API  —  cropeye-grapes-admin-production
//
//  This is the REAL stage engine the production web app
//  (useGrapesStage / CropStageValue / CropStageCandles) reads from — a
//  completely different service from the plot-layer host used elsewhere
//  in this app (that one is a real, separately-documented endpoint, but
//  isn't what computes a vineyard's actual current stage).
//
//  Two calls, in order:
//    1. GET /grapes-schedule/{plot}         -- latest foundation/fruit
//       pruning dates on file for this plot (non-fatal if it fails: the
//       stages endpoint falls back to whatever it has stored itself)
//    2. GET /grapes/stages?plot_name=...&plantation_date=...&fruit_pruning_date=...
//       -- the actual current stage + season progress
//
//  `plot_name` is the backend's plot id with any "/" replaced by "_"
//  (e.g. "674/936" -> "674_936") -- see sanitizePlotId below.
//
//  The response shape here is deliberately NOT the same as a typical
//  "list of every stage with explicit date ranges" calendar API: there's
//  one `current_stage` object, and `season_day` / `season_length_days` /
//  `not_started` at the top level drive the text card the web app shows.
//  `stages` (plural) may carry the full S1..S12 list with the same
//  per-stage shape as `current_stage` for a calendar-style view, but
//  that isn't guaranteed by the spec we were given -- handled
//  defensively below, so the calendar view just degrades to showing only
//  today's current stage if that list isn't usable.
// ═══════════════════════════════════════════════════════════════════════════

class CropStageApiException implements Exception {
  final String message;
  /// True when the server rejected this plot specifically because its crop
  /// isn't Grapes (parsed from a {"detail": "..."} body on the old API).
  /// Kept for UI compatibility; the grapes-admin API hasn't been observed
  /// to return this shape, but it's harmless to keep checking for it.
  final bool isNotGrapesPlot;
  const CropStageApiException(this.message, {this.isNotGrapesPlot = false});
  @override
  String toString() => message;
}

/// One stage entry — used for both the top-level `current_stage` object
/// and (if present) each item of the `stages` array, since they share the
/// same field shape per the API spec.
class GrapesStage {
  final int stageNumber;
  final String stageName;
  final int durationDays;
  final int stageDay;          // elapsed days within this stage
  final String stageDaysLabel; // e.g. "1/21"
  final String status;         // "current" | likely "upcoming"/"completed" for others
  final DateTime? startDate;
  final DateTime? endDate;
  final bool overdue;

  const GrapesStage({
    required this.stageNumber,
    required this.stageName,
    required this.durationDays,
    required this.stageDay,
    required this.stageDaysLabel,
    required this.status,
    required this.startDate,
    required this.endDate,
    required this.overdue,
  });

  bool get isCurrent => status.toLowerCase() == 'current';

  bool coversDate(DateTime day) {
    final s = startDate;
    if (s == null) return false;
    final d = DateTime(day.year, day.month, day.day);
    final start = DateTime(s.year, s.month, s.day);
    if (endDate != null) {
      // API gives an explicit end_date (inclusive) rather than us having
      // to derive one from duration_days.
      final end = DateTime(endDate!.year, endDate!.month, endDate!.day);
      return !d.isBefore(start) && !d.isAfter(end);
    }
    final endExclusive = start.add(Duration(days: durationDays));
    return !d.isBefore(start) && d.isBefore(endExclusive);
  }

  factory GrapesStage.fromJson(Map<String, dynamic> j) => GrapesStage(
        stageNumber: (j['stage_number'] as num?)?.toInt() ?? 0,
        stageName: (j['stage_name'] ?? '').toString(),
        durationDays: (j['duration_days'] as num?)?.toInt() ?? 0,
        stageDay: (j['stage_day'] as num?)?.toInt() ?? 0,
        stageDaysLabel: (j['stage_days_label'] ?? '').toString(),
        status: (j['status'] ?? '').toString(),
        startDate: DateTime.tryParse((j['start_date'] ?? '').toString()),
        endDate: DateTime.tryParse((j['end_date'] ?? '').toString()),
        overdue: j['overdue'] == true,
      );
}

/// Full response of GET /grapes/stages for one plot.
class CropStagesResult {
  final String plotName;
  final String? fruitPruningDate;
  final DateTime? asOfDate;
  final int? seasonDay;
  final int? seasonLengthDays;
  final String seasonDaysLabel; // e.g. "229/364"
  final bool notStarted;
  final GrapesStage? currentStage;
  /// Full per-stage list, if the server included one -- NOT guaranteed by
  /// the spec. Empty when absent; callers should degrade gracefully
  /// (e.g. show only the current stage) rather than assume this is full.
  final List<GrapesStage> stages;

  const CropStagesResult({
    required this.plotName,
    required this.fruitPruningDate,
    required this.asOfDate,
    required this.seasonDay,
    required this.seasonLengthDays,
    required this.seasonDaysLabel,
    required this.notStarted,
    required this.currentStage,
    required this.stages,
  });

  /// Mirrors the web app's exact display rule (CropStageValue.tsx).
  bool get seasonOver =>
      (currentStage?.overdue == true) ||
      (seasonDay != null && seasonLengthDays != null && seasonDay! > seasonLengthDays!);

  /// "Season ended" / "Not started" / the current stage's name, in that
  /// priority order -- same logic the web card uses.
  String get titleText =>
      seasonOver ? 'Season ended' : (notStarted ? 'Not started' : (currentStage?.stageName ?? '-'));

  /// "S8 of 12" -- only meaningful when the full stage list came through.
  int get totalStages => stages.length;

  GrapesStage? stageForDate(DateTime day) {
    for (final s in stages) {
      if (s.coversDate(day)) return s;
    }
    return null;
  }

  factory CropStagesResult.fromJson(Map<String, dynamic> j) {
    GrapesStage? current;
    final rawCurrent = j['current_stage'];
    if (rawCurrent is Map) {
      try {
        current = GrapesStage.fromJson(Map<String, dynamic>.from(rawCurrent));
      } catch (_) {
        current = null;
      }
    }

    final stages = <GrapesStage>[];
    final rawStages = j['stages'];
    if (rawStages is List) {
      for (final s in rawStages) {
        if (s is Map) {
          try {
            stages.add(GrapesStage.fromJson(Map<String, dynamic>.from(s)));
          } catch (_) {
            // one malformed entry shouldn't take down the whole list
          }
        }
      }
      stages.sort((a, b) => a.stageNumber.compareTo(b.stageNumber));
    }

    return CropStagesResult(
      plotName: (j['plot_name'] ?? '').toString(),
      fruitPruningDate: j['fruit_pruning_date']?.toString(),
      asOfDate: DateTime.tryParse((j['as_of_date'] ?? '').toString()),
      seasonDay: (j['season_day'] as num?)?.toInt(),
      seasonLengthDays: (j['season_length_days'] as num?)?.toInt(),
      seasonDaysLabel: (j['season_days_label'] ?? '').toString(),
      notStarted: j['not_started'] == true,
      currentStage: current,
      stages: stages,
    );
  }
}

class CropStageApi {
  static String get baseUrl => AppEnv.grapesAdminBaseUrl;

  /// "674/936" -> "674_936" -- the API's own plot-id convention.
  static String sanitizePlotId(String plotId) => plotId.trim().replaceAll('/', '_');

  static String _cacheKey(String plot) => 'crop_stage_v2:$plot';

  static CropStagesResult? peek(String plotName) =>
      ApiResponseCache.peek<CropStagesResult>(_cacheKey(sanitizePlotId(plotName)));

  static void clearCache([String? plotName]) {
    if (plotName == null) {
      ApiResponseCache.invalidatePrefix('crop_stage_v2:');
      return;
    }
    ApiResponseCache.invalidateWhere((k) => k == _cacheKey(sanitizePlotId(plotName)));
  }

  /// Fetches the current growth-stage info for [plotName] (any raw plot
  /// identifier -- this sanitizes it). GRAPES ONLY, by convention of what
  /// this API models; callers are still expected to only show this UI for
  /// plots they've already decided are Grapes (see
  /// DiaryCalendarScreen._plotIsGrapes) since this API has no crop
  /// parameter to reject a non-Grapes plot with.
  static Future<CropStagesResult> fetchStages({
    required String plotName,
    bool forceRefresh = false,
  }) async {
    final plot = sanitizePlotId(plotName);
    if (plot.isEmpty) throw const CropStageApiException('plot_name is empty');

    return ApiResponseCache.getOrFetch(
      _cacheKey(plot),
      () => _fetchInternal(plot),
      ttl: const Duration(hours: 6),
      force: forceRefresh,
    );
  }

  static Future<CropStagesResult> _fetchInternal(String plot) async {
    // Step 1: latest pruning-date schedule for this plot. Non-fatal --
    // "If schedule fails, still call /grapes/stages with only plot_name
    // (backend uses stored dates)."
    String? plantationDateParam;
    String? fruitPruningDateParam;
    try {
      final scheduleUri = Uri.parse('$baseUrl/grapes-schedule/$plot');
      dev.log('► GRAPES SCHEDULE GET $scheduleUri');
      final r = await http
          .get(scheduleUri, headers: const {'accept': 'application/json'})
          .timeout(const Duration(seconds: 20));
      dev.log('◄ GRAPES SCHEDULE ${r.statusCode}  ${r.body}');
      if (r.statusCode == 200) {
        final decoded = jsonDecode(r.body);
        if (decoded is Map) {
          // Per spec: schedule's `foundation_pruning_date` is sent to the
          // stages call AS `plantation_date` -- not a typo, that's the
          // query param name the stages endpoint actually expects it under.
          final foundation = decoded['foundation_pruning_date'];
          if (foundation != null && foundation.toString().trim().isNotEmpty) {
            plantationDateParam = foundation.toString().trim();
          }
          final fruit = decoded['fruit_pruning_date'];
          if (fruit != null && fruit.toString().trim().isNotEmpty) {
            fruitPruningDateParam = fruit.toString().trim();
          }
        }
      }
    } catch (e) {
      dev.log('◄ GRAPES SCHEDULE failed (non-fatal, continuing): $e');
    }

    // Step 2: the actual stage data.
    final query = <String, String>{'plot_name': plot};
    if (plantationDateParam != null) query['plantation_date'] = plantationDateParam;
    if (fruitPruningDateParam != null) query['fruit_pruning_date'] = fruitPruningDateParam;

    final uri = Uri.parse('$baseUrl/grapes/stages').replace(queryParameters: query);
    dev.log('► GRAPES STAGES GET $uri');

    http.Response r;
    try {
      r = await http
          .get(uri, headers: const {'accept': 'application/json'})
          .timeout(const Duration(seconds: 30));
    } on TimeoutException {
      dev.log('◄ GRAPES STAGES timed out');
      throw const CropStageApiException('Timed out fetching crop stages.');
    } catch (e) {
      dev.log('◄ GRAPES STAGES request error: $e');
      final msg = e.toString();
      if (msg.contains('ClientFailed') ||
          msg.contains('Failed to fetch') ||
          msg.contains('SocketException') ||
          msg.contains('XMLHttpRequest')) {
        throw const CropStageApiException(
            'Network error while fetching crop stages. Check your connection and try again.');
      }
      throw CropStageApiException('Request failed: $e');
    }

    dev.log('◄ GRAPES STAGES ${r.statusCode}  ${r.body}');

    if (r.statusCode != 200) {
      String? detail;
      try {
        final body = jsonDecode(r.body);
        if (body is Map) {
          final rawDetail = body['detail'];
          if (rawDetail is String) {
            detail = rawDetail;
          } else if (rawDetail is List) {
            detail = rawDetail.map((e) {
              if (e is Map) {
                final loc = (e['loc'] is List) ? (e['loc'] as List).join('.') : '';
                final msg = e['msg']?.toString() ?? e.toString();
                return loc.isNotEmpty ? '$loc: $msg' : msg;
              }
              return e.toString();
            }).join('; ');
          }
        }
      } catch (_) {
        // not JSON / no detail field -- fall through to raw dump below
      }
      if (detail != null && detail.isNotEmpty) {
        throw CropStageApiException('(${r.statusCode}) $detail');
      }
      throw CropStageApiException(
          'HTTP ${r.statusCode}: ${r.body.length > 200 ? r.body.substring(0, 200) : r.body}');
    }

    final decoded = jsonDecode(r.body);
    if (decoded is! Map<String, dynamic>) {
      throw const CropStageApiException('Invalid JSON (expected object)');
    }
    return CropStagesResult.fromJson(decoded);
  }
}
