import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  PATH LOG SERVICE
//  Stores last 5 user-walked/measured paths persistently.
//  Each entry keeps: timestamp, distance (m), list of [lat,lng] points.
// ═══════════════════════════════════════════════════════════════════════════

class PathLogEntry {
  final String id;
  final DateTime timestamp;
  final double distanceM;       // total path length in metres
  final List<List<double>> points; // [[lat,lng], ...]
  final String label;           // e.g. "Tractor Path 1", "Distance 2"
  final String note;            // optional farmer-written note about this walk

  const PathLogEntry({
    required this.id,
    required this.timestamp,
    required this.distanceM,
    required this.points,
    required this.label,
    this.note = '',
  });

  Map<String, dynamic> toJson() => {
    'id':         id,
    'timestamp':  timestamp.toIso8601String(),
    'distanceM':  distanceM,
    'points':     points,
    'label':      label,
    'note':       note,
  };

  factory PathLogEntry.fromJson(Map<String, dynamic> j) => PathLogEntry(
    id:         j['id'] as String,
    timestamp:  DateTime.parse(j['timestamp'] as String),
    distanceM:  (j['distanceM'] as num).toDouble(),
    points:     (j['points'] as List)
        .map((p) => (p as List).map((v) => (v as num).toDouble()).toList())
        .toList(),
    label:      j['label'] as String,
    note:       j['note'] as String? ?? '',
  );

  String get formattedDistance {
    if (distanceM >= 1000) {
      return '${(distanceM / 1000).toStringAsFixed(2)} km';
    }
    return '${distanceM.toStringAsFixed(1)} m';
  }

  String get formattedDate {
    final d = timestamp;
    final months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final ampm = d.hour < 12 ? 'AM' : 'PM';
    final min = d.minute.toString().padLeft(2, '0');
    return '${d.day} ${months[d.month - 1]} ${d.year}  $h:$min $ampm';
  }
}

class PathLogService {
  static const _kPaths = 'path_log_v1';
  static const _maxEntries = 5;

  /// Save a new path. Keeps only the latest 5.
  static Future<void> savePath(PathLogEntry entry) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await getPaths();
    final updated = [entry, ...existing].take(_maxEntries).toList();
    final json = updated.map((e) => jsonEncode(e.toJson())).toList();
    await prefs.setStringList(_kPaths, json);
  }

  /// Get all stored paths (newest first).
  static Future<List<PathLogEntry>> getPaths() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_kPaths) ?? [];
    return raw.map((s) {
      try {
        return PathLogEntry.fromJson(jsonDecode(s) as Map<String, dynamic>);
      } catch (_) {
        return null;
      }
    }).whereType<PathLogEntry>().toList();
  }

  static Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kPaths);
  }
}
