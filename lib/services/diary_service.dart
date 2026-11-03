import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'diary_api_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  FARM DIARY — automatic, timestamped log of everything that happens on
//  this farmer's account: sensor readings, path recordings, language
//  changes, applied recommendations, completed routine tasks, crop growth
//  stage transitions, and market price snapshots. The farmer never has to
//  type anything in — every entry is written by the app itself, from the
//  place in the code where that event already happens.
//
//  Storage: SharedPreferences, JSON-encoded, newest first, capped at
//  _maxEntries so it can't grow unbounded on a long-lived install. This
//  mirrors the same pattern PathLogService already uses in this app.
// ═══════════════════════════════════════════════════════════════════════════

enum DiaryCategory {
  soilNpk,
  pathRecorded,
  soilMoisture,
  waterUptake,
  waterBalance,
  language,
  recommendation,
  routine,
  cropStage,
  marketPrice,
  plot,
  alert,
  scan,
  booking,
  chat,
  account,
  layer,
  streak,
  weather,
  pesticide,
  fertilizer,
  spraying,
  irrigation,
  aiPlan,
  fieldScore,
  carbonCredit,
  other,
}

extension DiaryCategoryX on DiaryCategory {
  /// Emoji used as the entry's leading icon in the diary list.
  String get emoji {
    switch (this) {
      case DiaryCategory.soilNpk:        return '🧪';
      case DiaryCategory.pathRecorded:   return '🚜';
      case DiaryCategory.soilMoisture:   return '💧';
      case DiaryCategory.waterUptake:    return '🌿';
      case DiaryCategory.waterBalance:   return '🌊';
      case DiaryCategory.language:       return '🌐';
      case DiaryCategory.recommendation: return '✅';
      case DiaryCategory.routine:        return '📋';
      case DiaryCategory.cropStage:      return '🌱';
      case DiaryCategory.marketPrice:    return '📈';
      case DiaryCategory.plot:           return '🗺️';
      case DiaryCategory.alert:          return '⚠️';
      case DiaryCategory.scan:           return '📷';
      case DiaryCategory.booking:        return '📦';
      case DiaryCategory.chat:           return '💬';
      case DiaryCategory.account:        return '👤';
      case DiaryCategory.layer:          return '🗂️';
      case DiaryCategory.streak:         return '🔥';
      case DiaryCategory.weather:        return '☁️';
      case DiaryCategory.pesticide:      return '🐛';
      case DiaryCategory.fertilizer:     return '🌾';
      case DiaryCategory.spraying:       return '🧴';
      case DiaryCategory.irrigation:     return '🚿';
      case DiaryCategory.aiPlan:         return '🤖';
      case DiaryCategory.fieldScore:     return '🏆';
      case DiaryCategory.carbonCredit:   return '🌍';
      case DiaryCategory.other:          return '📝';
    }
  }

  Color get color {
    switch (this) {
      case DiaryCategory.soilNpk:        return const Color(0xFF2E7D32);
      case DiaryCategory.pathRecorded:   return const Color(0xFF6D4C41);
      case DiaryCategory.soilMoisture:   return const Color(0xFF0288D1);
      case DiaryCategory.waterUptake:    return const Color(0xFF00897B);
      case DiaryCategory.waterBalance:   return const Color(0xFF1565C0);
      case DiaryCategory.language:       return const Color(0xFF6A1B9A);
      case DiaryCategory.recommendation: return const Color(0xFF2E7D32);
      case DiaryCategory.routine:        return const Color(0xFF00695C);
      case DiaryCategory.cropStage:      return const Color(0xFF558B2F);
      case DiaryCategory.marketPrice:    return const Color(0xFFEF6C00);
      case DiaryCategory.plot:           return const Color(0xFF00796B);
      case DiaryCategory.alert:          return const Color(0xFFD32F2F);
      case DiaryCategory.scan:           return const Color(0xFF7B1FA2);
      case DiaryCategory.booking:        return const Color(0xFF5D4037);
      case DiaryCategory.chat:           return const Color(0xFF1976D2);
      case DiaryCategory.account:        return const Color(0xFF455A64);
      case DiaryCategory.layer:          return const Color(0xFF00838F);
      case DiaryCategory.streak:         return const Color(0xFFEF6C00);
      case DiaryCategory.weather:        return const Color(0xFF546E7A);
      case DiaryCategory.pesticide:      return const Color(0xFFC62828);
      case DiaryCategory.fertilizer:     return const Color(0xFF8D6E63);
      case DiaryCategory.spraying:       return const Color(0xFF7CB342);
      case DiaryCategory.irrigation:     return const Color(0xFF0277BD);
      case DiaryCategory.aiPlan:         return const Color(0xFF5E35B1);
      case DiaryCategory.fieldScore:     return const Color(0xFFF9A825);
      case DiaryCategory.carbonCredit:   return const Color(0xFF00897B);
      case DiaryCategory.other:          return const Color(0xFF616161);
    }
  }

  /// Human-readable label used in the diary calendar's manual entry form.
  String get label {
    switch (this) {
      case DiaryCategory.soilNpk:        return 'Soil NPK';
      case DiaryCategory.pathRecorded:   return 'Path Recorded';
      case DiaryCategory.soilMoisture:   return 'Soil Moisture';
      case DiaryCategory.waterUptake:    return 'Water Uptake';
      case DiaryCategory.waterBalance:   return 'Water Balance';
      case DiaryCategory.language:       return 'Settings';
      case DiaryCategory.recommendation: return 'Recommendation';
      case DiaryCategory.routine:        return 'Routine Task';
      case DiaryCategory.cropStage:      return 'Crop Stage';
      case DiaryCategory.marketPrice:    return 'Market Price';
      case DiaryCategory.plot:           return 'Plot';
      case DiaryCategory.alert:          return 'Alert';
      case DiaryCategory.scan:           return 'Scan';
      case DiaryCategory.booking:        return 'Booking';
      case DiaryCategory.chat:           return 'CropO Chat';
      case DiaryCategory.account:        return 'Account';
      case DiaryCategory.layer:          return 'Map Layer';
      case DiaryCategory.streak:         return 'Streak';
      case DiaryCategory.weather:        return 'Weather';
      case DiaryCategory.pesticide:      return 'Pesticide';
      case DiaryCategory.fertilizer:     return 'Fertilizer';
      case DiaryCategory.spraying:       return 'Spraying';
      case DiaryCategory.irrigation:     return 'Irrigation';
      case DiaryCategory.aiPlan:         return 'AI Suggested Plan';
      case DiaryCategory.fieldScore:     return 'Field Score';
      case DiaryCategory.carbonCredit:   return 'Carbon Credit';
      case DiaryCategory.other:          return 'Other';
    }
  }

  /// The default unit shown in the manual-entry form for this category
  /// (farmer can still overwrite it before saving).
  String get defaultUnit {
    switch (this) {
      case DiaryCategory.pesticide:   return 'ml/acre';
      case DiaryCategory.fertilizer: return 'kg/acre';
      case DiaryCategory.spraying:   return 'L';
      case DiaryCategory.irrigation: return 'mm';
      case DiaryCategory.soilNpk:    return 'kg/ha';
      case DiaryCategory.fieldScore: return '/100';
      case DiaryCategory.carbonCredit: return '₹';
      default:                       return '';
    }
  }

  String get storageKey => name;

  static DiaryCategory fromStorageKey(String key) {
    final k = key.trim();
    return DiaryCategory.values.firstWhere(
      (c) => c.name == k || c.name.toLowerCase() == k.toLowerCase(),
      orElse: () => DiaryCategory.other,
    );
  }
}

class DiaryEntry {
  final String id;
  final DateTime timestamp;
  final DiaryCategory category;
  final String title;   // short headline, e.g. "Soil NPK updated"
  final String detail;  // free-text note, e.g. "Applied along the eastern bund"
  final num? value;     // structured numeric amount, e.g. 250
  final String? unit;   // unit for value, e.g. "ml/acre"
  final bool manual;    // true if the farmer typed/edited this entry themselves
  final String? plot;   // plotNameForAnalysis this entry belongs to, if scoped to one field
  final bool remind;
  final String status; // planned | done | cancelled

  const DiaryEntry({
    required this.id,
    required this.timestamp,
    required this.category,
    required this.title,
    this.detail = '',
    this.value,
    this.unit,
    this.manual = false,
    this.plot,
    this.remind = false,
    this.status = 'done',
  });

  /// Server rows use UUID ids; local auto-logs use epoch micros.
  bool get isServerBacked => id.contains('-');

  /// UI hint only — never used to hide rows from the day list.
  bool get showsPlannedReminder =>
      status == 'planned' && timestamp.isAfter(DateTime.now());

  /// Value + unit combined for display, e.g. "250 ml/acre". Empty if no value set.
  String get valueLabel {
    if (value == null) return '';
    final v = value == value!.roundToDouble() ? value!.toInt().toString() : value.toString();
    return unit == null || unit!.isEmpty ? v : '$v $unit';
  }

  DiaryEntry copyWith({
    DateTime? timestamp,
    DiaryCategory? category,
    String? title,
    String? detail,
    num? value,
    bool clearValue = false,
    String? unit,
    bool? manual,
    String? plot,
    bool? remind,
    String? status,
  }) => DiaryEntry(
    id: id,
    timestamp: timestamp ?? this.timestamp,
    category: category ?? this.category,
    title: title ?? this.title,
    detail: detail ?? this.detail,
    value: clearValue ? null : (value ?? this.value),
    unit: unit ?? this.unit,
    manual: manual ?? this.manual,
    plot: plot ?? this.plot,
    remind: remind ?? this.remind,
    status: status ?? this.status,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'timestamp': timestamp.toIso8601String(),
    'category': category.storageKey,
    'title': title,
    'detail': detail,
    if (value != null) 'value': value,
    if (unit != null) 'unit': unit,
    'manual': manual,
    if (plot != null) 'plot': plot,
    'remind': remind,
    'status': status,
  };

  factory DiaryEntry.fromJson(Map<String, dynamic> j) {
    num? parseValue(dynamic raw) {
      if (raw is num) return raw;
      if (raw is String) return num.tryParse(raw.trim());
      return null;
    }

    final tsRaw = j['timestamp']?.toString() ?? '';
    final parsed = DateTime.tryParse(tsRaw) ?? DateTime.now();
    return DiaryEntry(
      id: j['id']?.toString() ?? '',
      timestamp: parsed.isUtc ? parsed.toLocal() : parsed,
      category: DiaryCategoryX.fromStorageKey(j['category'] as String? ?? 'other'),
      title: j['title'] as String? ?? '',
      detail: j['detail'] as String? ?? '',
      value: parseValue(j['value']),
      unit: j['unit'] as String?,
      manual: j['manual'] as bool? ?? false,
      plot: j['plot'] as String?,
      remind: j['remind'] as bool? ?? false,
      status: j['status']?.toString() ?? 'done',
    );
  }

  String get formattedTime {
    final h = timestamp.hour % 12 == 0 ? 12 : timestamp.hour % 12;
    final m = timestamp.minute.toString().padLeft(2, '0');
    final ampm = timestamp.hour < 12 ? 'AM' : 'PM';
    return '$h:$m $ampm';
  }
}

class DiaryService {
  static const _kDiary = 'farm_diary_v1';
  static const _maxEntries = 500;

  /// Categories the farmer sees in the diary calendar. Live market prices
  /// and alert notifications are recorded elsewhere in the app already —
  /// they're deliberately excluded from the personal diary view.
  static const excludedFromDiary = {DiaryCategory.marketPrice, DiaryCategory.alert, DiaryCategory.aiPlan};

  /// Categories a farmer can pick from when adding a manual diary entry.
  static const manualCategories = [
    DiaryCategory.pesticide,
    DiaryCategory.fertilizer,
    DiaryCategory.spraying,
    DiaryCategory.irrigation,
    DiaryCategory.recommendation,
    DiaryCategory.routine,
    DiaryCategory.cropStage,
    DiaryCategory.other,
  ];

  /// Writes one entry to the diary. Call this from wherever the real event
  /// already happens in the app — the diary never prompts the farmer for
  /// input, it just observes.
  static Future<void> log({
    required DiaryCategory category,
    required String title,
    String detail = '',
    num? value,
    String? unit,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = await getEntries();
      final entry = DiaryEntry(
        id: '${DateTime.now().microsecondsSinceEpoch}',
        timestamp: DateTime.now(),
        category: category,
        title: title,
        detail: detail,
        value: value,
        unit: unit,
      );
      final updated = [entry, ...existing].take(_maxEntries).toList();
      final json = updated.map((e) => jsonEncode(e.toJson())).toList();
      await prefs.setStringList(_kDiary, json);
    } catch (_) {
      // Diary logging must never crash or block the real action it's
      // recording — fail silently, the farmer's actual task still succeeds.
    }
  }

  /// Same as log(), but skips writing if the most recent entry in this
  /// category already has the exact same detail text — avoids flooding
  /// the diary with duplicate snapshots every time a screen that fetches
  /// this data happens to be reopened with unchanged values.
  static Future<void> logIfChanged({
    required DiaryCategory category,
    required String title,
    String detail = '',
    num? value,
    String? unit,
  }) async {
    final existing = await getEntries(filter: category);
    if (existing.isNotEmpty && existing.first.detail == detail) return;
    await log(category: category, title: title, detail: detail, value: value, unit: unit);
  }

  /// Farmer adds an entry. Future times POST to the server (source of truth
  /// for reminders). Local cache is only an offline fallback for past logs.
  static Future<DiaryEntry> addManualEntry({
    required DateTime timestamp,
    required DiaryCategory category,
    required String title,
    String detail = '',
    num? value,
    String? unit,
    String? plot,
  }) async {
    final isFuture = timestamp.isAfter(DateTime.now());
    try {
      final created = await DiaryApiService.create(
        timestamp: timestamp,
        category: category,
        title: title,
        detail: detail,
        value: value,
        unit: unit,
        plot: plot,
        manual: true,
      );
      await _upsertLocal(created);
      return created;
    } catch (e) {
      if (isFuture) rethrow;
      final entry = DiaryEntry(
        id: '${DateTime.now().microsecondsSinceEpoch}',
        timestamp: timestamp,
        category: category,
        title: title,
        detail: detail,
        value: value,
        unit: unit,
        manual: true,
        plot: plot,
        remind: false,
        status: 'done',
      );
      await _upsertLocal(entry);
      return entry;
    }
  }

  /// Farmer edits an existing entry (any field). Used by the diary calendar's
  /// edit sheet — every diary entry is editable.
  static Future<void> updateEntry(DiaryEntry updated) async {
    if (updated.isServerBacked) {
      final patched = await DiaryApiService.patch(updated.id, {
        'timestamp': DiaryApiService.timestampIst(updated.timestamp),
        'category': updated.category.storageKey,
        'title': updated.title,
        'detail': updated.detail,
        'value': updated.value,
        'unit': updated.unit,
        if (updated.plot != null) 'plot': updated.plot,
      });
      await _upsertLocal(patched);
      return;
    }
    await _upsertLocal(updated);
  }

  static Future<void> deleteEntry(String id) async {
    if (id.contains('-')) {
      await DiaryApiService.delete(id);
    }
    final prefs = await SharedPreferences.getInstance();
    final existing = await getEntries();
    final remaining = existing.where((e) => e.id != id).toList();
    final json = remaining.map((e) => jsonEncode(e.toJson())).toList();
    await prefs.setStringList(_kDiary, json);
  }

  static Future<void> _upsertLocal(DiaryEntry entry) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await getEntries();
    final updated = [entry, ...existing.where((e) => e.id != entry.id)]
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final json = updated.take(_maxEntries).map((e) => jsonEncode(e.toJson())).toList();
    await prefs.setStringList(_kDiary, json);
  }

  /// Uploads leftover local-only manual rows so planned reminders exist on
  /// the server after this app update (old installs stored them on-device).
  static Future<void> _promoteUnsyncedManuals(List<DiaryEntry> localOnly) async {
    for (final e in localOnly) {
      try {
        final created = await DiaryApiService.create(
          timestamp: e.timestamp,
          category: e.category,
          title: e.title,
          detail: e.detail,
          value: e.value,
          unit: e.unit,
          plot: e.plot,
          manual: true,
        );
        final prefs = await SharedPreferences.getInstance();
        final existing = await getEntries();
        final updated = [created, ...existing.where((row) => row.id != e.id && row.id != created.id)]
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
        await prefs.setStringList(
          _kDiary,
          updated.take(_maxEntries).map((row) => jsonEncode(row.toJson())).toList(),
        );
      } catch (_) {}
    }
  }

  static Future<void> _mergeRemote(List<DiaryEntry> remote) async {
    if (remote.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final existing = await getEntries();
    final byId = <String, DiaryEntry>{
      for (final e in existing) e.id: e,
    };
    for (final e in remote) {
      byId[e.id] = e;
    }
    final merged = byId.values.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final json = merged.take(_maxEntries).map((e) => jsonEncode(e.toJson())).toList();
    await prefs.setStringList(_kDiary, json);
  }

  /// All entries, newest first. Optionally filtered to one category.
  static Future<List<DiaryEntry>> getEntries({DiaryCategory? filter}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_kDiary) ?? [];
    final all = raw.map((s) {
      try {
        return DiaryEntry.fromJson(jsonDecode(s) as Map<String, dynamic>);
      } catch (_) {
        return null;
      }
    }).whereType<DiaryEntry>().toList();
    if (filter == null) return all;
    return all.where((e) => e.category == filter).toList();
  }

  /// Entries visible in the diary calendar/day view — excludes live market
  /// prices and alert notifications.
  static Future<List<DiaryEntry>> getDiaryVisibleEntries() async {
    final all = await getEntries();
    return all.where((e) => !excludedFromDiary.contains(e.category)).toList();
  }

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// Diary-visible entries for one calendar day, oldest first (reads like a log).
  /// Server list is the source of truth; local auto-logs are merged in.
  /// Do not drop future planned rows with DateTime.now().
  static Future<List<DiaryEntry>> getEntriesForDay(DateTime day) async {
    List<DiaryEntry> remote = const [];
    try {
      remote = await DiaryApiService.fetchByDate(day);
      await _mergeRemote(remote);
    } catch (_) {
      remote = const [];
    }
    final local = await getDiaryVisibleEntries();
    final unsynced = local.where((e) =>
        _isSameDay(e.timestamp, day) && !e.isServerBacked && e.manual).toList();
    await _promoteUnsyncedManuals(unsynced);
    final refreshed = await getDiaryVisibleEntries();
    final byId = <String, DiaryEntry>{
      for (final e in remote.where((e) => !excludedFromDiary.contains(e.category))) e.id: e,
      for (final e in refreshed.where((e) => _isSameDay(e.timestamp, day))) e.id: e,
    };
    final matches = byId.values.toList()
      ..sort((a, b) {
        final t = a.timestamp.compareTo(b.timestamp);
        return t != 0 ? t : a.id.compareTo(b.id);
      });
    return matches;
  }

  /// Diary-visible entries within [start, end] inclusive, oldest first.
  static Future<List<DiaryEntry>> getEntriesInRange(DateTime start, DateTime end) async {
    try {
      final remote = await DiaryApiService.fetchRange(start, end);
      await _mergeRemote(remote);
    } catch (_) {}
    final all = await getDiaryVisibleEntries();
    final s = DateTime(start.year, start.month, start.day);
    final e = DateTime(end.year, end.month, end.day, 23, 59, 59);
    final matches = all.where((entry) =>
        !entry.timestamp.isBefore(s) && !entry.timestamp.isAfter(e)).toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return matches;
  }

  /// Set of day-numbers (1-31) that have at least one diary-visible entry in
  /// the given month — used to draw the dot markers on the calendar grid.
  static Future<Map<int, Set<DiaryCategory>>> categoriesByDayInMonth(DateTime month) async {
    final start = DateTime(month.year, month.month, 1);
    final end = DateTime(month.year, month.month + 1, 0);
    try {
      final remote = await DiaryApiService.fetchRange(start, end);
      await _mergeRemote(remote);
    } catch (_) {}
    final all = await getDiaryVisibleEntries();
    final result = <int, Set<DiaryCategory>>{};
    for (final e in all) {
      if (e.timestamp.year == month.year && e.timestamp.month == month.month) {
        result.putIfAbsent(e.timestamp.day, () => {}).add(e.category);
      }
    }
    return result;
  }

  static Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kDiary);
  }
}
