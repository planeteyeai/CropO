import 'package:shared_preferences/shared_preferences.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  RECOMMENDATION STORE  — persists applied recommendations per field
// ═══════════════════════════════════════════════════════════════════════════

class RecommendationStore {
  static const _prefix = 'rec_applied_';

  /// Returns a set of applied recommendation keys (e.g. "water", "pest")
  static Future<Set<String>> loadApplied(String fieldId) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_prefix${fieldId}_applied';
    final list = prefs.getStringList(key) ?? [];
    return list.toSet();
  }

  static Future<void> setApplied(
      String fieldId, String recKey, bool applied) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_prefix${fieldId}_applied';
    final current = (prefs.getStringList(key) ?? []).toSet();
    if (applied) {
      current.add(recKey);
    } else {
      current.remove(recKey);
    }
    await prefs.setStringList(key, current.toList());
  }

  /// Save today's AI-generated plan text for a field
  static Future<void> saveTodayPlan(String fieldId, String plan) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('${_prefix}${fieldId}_plan', plan);
    await prefs.setString('${_prefix}${fieldId}_plan_date',
        DateTime.now().toIso8601String().substring(0, 10));
  }

  static Future<String?> loadTodayPlan(String fieldId) async {
    final prefs = await SharedPreferences.getInstance();
    final savedDate = prefs.getString('${_prefix}${fieldId}_plan_date');
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (savedDate == today) {
      return prefs.getString('${_prefix}${fieldId}_plan');
    }
    return null; // stale — needs regeneration
  }
}
