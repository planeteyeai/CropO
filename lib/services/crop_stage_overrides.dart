import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  CROP STAGE OVERRIDES
//
//  The /grapes_stages API gives a modeled stage calendar, but real fields
//  drift from the model (a stage starts a few days early/late, or the
//  farmer wants to note what they actually did). This stores small,
//  farmer-made corrections on top of that calendar, per plot:
//
//    • a replacement start date and/or duration for one stage
//    • a short free-text note — "what should be done" — shown on the
//      calendar for that stage's dates
//
//  Overrides are per plot + stage order, kept in SharedPreferences (no
//  backend endpoint for this exists), and are applied on top of whatever
//  the API returns each time the stage calendar is loaded.
// ═══════════════════════════════════════════════════════════════════════════

class CropStageOverride {
  final int order;
  final DateTime? startDate; // null = keep the API's start date
  final int? durationDays;   // null = keep the API's duration
  final String note;         // '' = no custom note

  const CropStageOverride({
    required this.order,
    this.startDate,
    this.durationDays,
    this.note = '',
  });

  bool get isEmpty => startDate == null && durationDays == null && note.trim().isEmpty;

  Map<String, dynamic> toJson() => {
        'order': order,
        'startDate': startDate?.toIso8601String(),
        'durationDays': durationDays,
        'note': note,
      };

  factory CropStageOverride.fromJson(Map<String, dynamic> j) => CropStageOverride(
        order: (j['order'] as num).toInt(),
        startDate: j['startDate'] == null ? null : DateTime.tryParse(j['startDate'] as String),
        durationDays: (j['durationDays'] as num?)?.toInt(),
        note: (j['note'] ?? '').toString(),
      );
}

class CropStageOverrides {
  CropStageOverrides._();

  static String _key(String plotName) => 'crop_stage_overrides:${plotName.trim()}';

  /// All overrides for [plotName], keyed by stage order.
  static Future<Map<int, CropStageOverride>> loadForPlot(String plotName) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(plotName));
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return {};
      final out = <int, CropStageOverride>{};
      for (final e in decoded) {
        if (e is Map<String, dynamic>) {
          final o = CropStageOverride.fromJson(e);
          out[o.order] = o;
        } else if (e is Map) {
          final o = CropStageOverride.fromJson(Map<String, dynamic>.from(e));
          out[o.order] = o;
        }
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  static Future<void> _saveAll(String plotName, Map<int, CropStageOverride> all) async {
    final prefs = await SharedPreferences.getInstance();
    final list = all.values.where((o) => !o.isEmpty).map((o) => o.toJson()).toList();
    if (list.isEmpty) {
      await prefs.remove(_key(plotName));
    } else {
      await prefs.setString(_key(plotName), jsonEncode(list));
    }
  }

  /// Saves/updates one stage's override for [plotName]. Pass nulls / empty
  /// note to clear that part of the override.
  static Future<void> saveOverride(
    String plotName, {
    required int order,
    DateTime? startDate,
    int? durationDays,
    String note = '',
  }) async {
    final all = await loadForPlot(plotName);
    all[order] = CropStageOverride(
      order: order,
      startDate: startDate,
      durationDays: durationDays,
      note: note,
    );
    await _saveAll(plotName, all);
  }

  static Future<void> clearOverride(String plotName, int order) async {
    final all = await loadForPlot(plotName);
    all.remove(order);
    await _saveAll(plotName, all);
  }

  static Future<void> clearAllForPlot(String plotName) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(plotName));
  }
}
