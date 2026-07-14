import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
      case DiaryCategory.other:          return const Color(0xFF616161);
    }
  }

  String get storageKey => name;

  static DiaryCategory fromStorageKey(String key) =>
      DiaryCategory.values.firstWhere((c) => c.name == key,
          orElse: () => DiaryCategory.other);
}

class DiaryEntry {
  final String id;
  final DateTime timestamp;
  final DiaryCategory category;
  final String title;   // short headline, e.g. "Soil NPK updated"
  final String detail;  // the actual value/description, e.g. "N: 67, P: 22, K: 45 kg/ha"

  const DiaryEntry({
    required this.id,
    required this.timestamp,
    required this.category,
    required this.title,
    this.detail = '',
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'timestamp': timestamp.toIso8601String(),
    'category': category.storageKey,
    'title': title,
    'detail': detail,
  };

  factory DiaryEntry.fromJson(Map<String, dynamic> j) => DiaryEntry(
    id: j['id'] as String,
    timestamp: DateTime.parse(j['timestamp'] as String),
    category: DiaryCategoryX.fromStorageKey(j['category'] as String? ?? 'other'),
    title: j['title'] as String? ?? '',
    detail: j['detail'] as String? ?? '',
  );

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

  /// Writes one entry to the diary. Call this from wherever the real event
  /// already happens in the app — the diary never prompts the farmer for
  /// input, it just observes.
  static Future<void> log({
    required DiaryCategory category,
    required String title,
    String detail = '',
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
  }) async {
    final existing = await getEntries(filter: category);
    if (existing.isNotEmpty && existing.first.detail == detail) return;
    await log(category: category, title: title, detail: detail);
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

  static Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kDiary);
  }
}
