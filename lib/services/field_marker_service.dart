import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/field_marker.dart';

/// On-device storage for field markers, scoped per plot. There's no backend
/// endpoint for this yet — this keeps markers working immediately and is
/// structured so a future sync-to-server pass just adds an upload step
/// alongside the local save, without changing how callers use this class.
class FieldMarkerService {
  static String _keyFor(String plotName) => 'field_markers::$plotName';

  static Future<List<FieldMarker>> load(String plotName) async {
    if (plotName.isEmpty) return [];
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyFor(plotName));
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => FieldMarker.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveAll(String plotName, List<FieldMarker> markers) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(markers.map((m) => m.toJson()).toList());
    await prefs.setString(_keyFor(plotName), raw);
  }

  static Future<List<FieldMarker>> add(String plotName, FieldMarker marker) async {
    final markers = await load(plotName);
    markers.add(marker);
    await _saveAll(plotName, markers);
    return markers;
  }

  static Future<List<FieldMarker>> remove(String plotName, String markerId) async {
    final markers = await load(plotName);
    markers.removeWhere((m) => m.id == markerId);
    await _saveAll(plotName, markers);
    return markers;
  }

  static Future<List<FieldMarker>> update(String plotName, FieldMarker updated) async {
    final markers = await load(plotName);
    final idx = markers.indexWhere((m) => m.id == updated.id);
    if (idx != -1) markers[idx] = updated;
    await _saveAll(plotName, markers);
    return markers;
  }
}
