import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import 'api_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  TODAY'S PLAN SERVICE
//  Generates a daily task list for a field using Gemini via the backend,
//  and caches the result for the current calendar day.
// ═══════════════════════════════════════════════════════════════════════════

class PlanTask {
  final String time;
  final String task;
  final String category;
  final String emoji;

  const PlanTask({
    required this.time,
    required this.task,
    required this.category,
    this.emoji = '🌱',
  });

  factory PlanTask.fromJson(Map<String, dynamic> j) => PlanTask(
        time:     j['time']     as String? ?? '',
        task:     j['task']     as String? ?? '',
        category: j['category'] as String? ?? 'Monitoring',
        emoji:    j['emoji']    as String? ?? '🌱',
      );

  Map<String, dynamic> toJson() => {
        'time':     time,
        'task':     task,
        'category': category,
        'emoji':    emoji,
      };
}

class TodaysPlanResult {
  final List<PlanTask> tasks;
  final String date; // yyyy-MM-dd the plan was generated for
  final bool aiGenerated;

  const TodaysPlanResult({
    required this.tasks,
    required this.date,
    this.aiGenerated = false,
  });

  factory TodaysPlanResult.fromJson(Map<String, dynamic> j) {
    final rawTasks = j['tasks'] as List? ?? [];
    return TodaysPlanResult(
      tasks: rawTasks
          .whereType<Map<String, dynamic>>()
          .map(PlanTask.fromJson)
          .toList(),
      date:        j['date']         as String? ?? '',
      aiGenerated: j['ai_generated'] as bool?   ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'tasks':        tasks.map((t) => t.toJson()).toList(),
        'date':         date,
        'ai_generated': aiGenerated,
      };
}

class TodaysPlanService {
  static const _kPrefix = 'todays_plan_v1_';

  static String _today() =>
      DateTime.now().toIso8601String().substring(0, 10); // yyyy-MM-dd

  static String _cacheKey(String plotName) =>
      '$_kPrefix${plotName}_${_today()}';

  /// Returns the cached plan without hitting the network.
  /// Returns null if there is no cached plan for today.
  static Future<TodaysPlanResult?> peekCached(String plotName) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey(plotName));
    if (raw == null) return null;
    try {
      return TodaysPlanResult.fromJson(
          jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Generates (or returns the cached) plan for the given field.
  /// Pass [forceRefresh] = true to bypass the cache and regenerate.
  static Future<TodaysPlanResult> generate({
    required FieldModel field,
    bool forceRefresh = false,
  }) async {
    final plot = field.plotNameForAnalysis.trim();

    // Return cache if available and not forced
    if (!forceRefresh) {
      final cached = await peekCached(plot);
      if (cached != null && cached.tasks.isNotEmpty) return cached;
    }

    // Fetch from backend
    final result = await _fetchFromBackend(field);
    await _cache(plot, result);
    return result;
  }

  static Future<TodaysPlanResult> _fetchFromBackend(FieldModel field) async {
    final today = _today();
    try {
      final raw = await ApiService.getTodaysPlan(
        plotName: field.plotNameForAnalysis,
        crop: field.crop,
        lat: field.center[0],
        lon: field.center[1],
      );
      if (raw != null) {
        final tasks = (raw['tasks'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(PlanTask.fromJson)
            .toList();
        return TodaysPlanResult(
            tasks: tasks,
            date: today,
            aiGenerated: raw['ai_generated'] as bool? ?? true);
      }
    } catch (_) {
      // fall through to default
    }
    return _defaultPlan(field.crop, today);
  }

  static Future<void> _cache(String plotName, TodaysPlanResult result) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _cacheKey(plotName), jsonEncode(result.toJson()));
  }

  /// Fallback static plan when the backend is unavailable.
  static TodaysPlanResult _defaultPlan(String crop, String date) {
    return TodaysPlanResult(date: date, tasks: [
      PlanTask(time: '6:00 AM', task: 'Morning field inspection for $crop', category: 'Monitoring',   emoji: '👀'),
      PlanTask(time: '7:00 AM', task: 'Check soil moisture levels',         category: 'Irrigation',  emoji: '💧'),
      PlanTask(time: '10:00 AM', task: 'Apply scheduled fertilizer dose',   category: 'Nutrition',   emoji: '🌿'),
      PlanTask(time: '4:00 PM', task: 'Evening pest scouting',              category: 'Pest Control',emoji: '🔍'),
      PlanTask(time: '6:00 PM', task: 'Log daily observations in diary',    category: 'Record',      emoji: '📓'),
    ]);
  }
}
