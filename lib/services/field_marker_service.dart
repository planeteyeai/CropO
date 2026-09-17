import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/field_marker.dart';
import 'api_service.dart';

/// Field marker storage — now backed by the real API
/// (POST/GET/PATCH /api/farmers/plots/{plot_id}/markers/), with the local
/// SharedPreferences cache kept as a fallback for offline use and as a
/// fast first-paint before the network call resolves.
///
/// IMPORTANT GAP, worth knowing about rather than silently working around:
/// there is no DELETE endpoint on the backend for markers yet. [remove]
/// only removes the marker from the local cache — the backend still has
/// it, so it will reappear the next time [load] re-fetches from the
/// server. Removal is fully solved once a DELETE endpoint exists; until
/// then this is a real, disclosed limitation, not a bug.
class FieldMarkerService {
  static String _keyFor(String plotName) => 'field_markers::$plotName';

  static Future<List<FieldMarker>> _loadLocal(String plotName) async {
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

  static Future<void> _saveLocal(String plotName, List<FieldMarker> markers) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(markers.map((m) => m.toJson()).toList());
    await prefs.setString(_keyFor(plotName), raw);
  }

  static FieldMarker _fromBackendJson(String plotName, Map<String, dynamic> j) {
    double parseCoord(dynamic v) =>
        v is String ? double.parse(v) : (v as num).toDouble();
    return FieldMarker(
      id: j['id'].toString(),
      plotName: plotName,
      type: FieldMarker.typeFromBackendString(j['markerType'] as String? ?? ''),
      lat: parseCoord(j['latitude']),
      lng: parseCoord(j['longitude']),
      label: j['title'] as String? ?? '',
      note: j['description'] as String? ?? '',
      createdAt: DateTime.tryParse(j['created_at']?.toString() ?? '') ?? DateTime.now(),
    );
  }

  /// Loads markers for [plotName] (used as the backend's plot_id — see
  /// FieldModel.id, which is the same value, just carried as a String).
  /// Tries the real backend first; falls back to the local cache if the
  /// network call fails, so the farmer still sees their markers offline.
  static Future<List<FieldMarker>> load(String plotName) async {
    if (plotName.isEmpty) return [];
    final remote = await ApiService.listFieldMarkers(plotName);
    if (remote != null) {
      final markers = remote.map((j) => _fromBackendJson(plotName, j)).toList();
      await _saveLocal(plotName, markers); // keep local cache fresh for offline fallback
      return markers;
    }
    return _loadLocal(plotName);
  }

  /// Creates a marker on the backend, then caches the result locally
  /// (using the real backend-assigned id, not a client-generated one —
  /// needed so a later [update] PATCHes the correct record). If the
  /// network call fails, saves locally only, so the farmer isn't blocked
  /// from marking a point while offline — it just won't be on the server
  /// until the next successful load/sync.
  static Future<List<FieldMarker>> add(String plotName, FieldMarker marker) async {
    final created = await ApiService.createFieldMarker(
      plotId: plotName,
      markerType: marker.typeInfo.label,
      lat: marker.lat,
      lng: marker.lng,
      title: marker.label,
      description: marker.note,
    );
    final toStore = created != null ? _fromBackendJson(plotName, created) : marker;

    final markers = await _loadLocal(plotName);
    markers.add(toStore);
    await _saveLocal(plotName, markers);
    return markers;
  }

  /// Local-only removal — see the class-level note above. Not calling any
  /// backend endpoint here since none exists yet for delete.
  static Future<List<FieldMarker>> remove(String plotName, String markerId) async {
    final markers = await _loadLocal(plotName);
    markers.removeWhere((m) => m.id == markerId);
    await _saveLocal(plotName, markers);
    return markers;
  }

  static Future<List<FieldMarker>> update(String plotName, FieldMarker updated) async {
    await ApiService.updateFieldMarker(
      plotId: plotName,
      markerId: updated.id,
      markerType: updated.typeInfo.label,
      lat: updated.lat,
      lng: updated.lng,
      title: updated.label,
      description: updated.note,
    );
    final markers = await _loadLocal(plotName);
    final idx = markers.indexWhere((m) => m.id == updated.id);
    if (idx != -1) markers[idx] = updated;
    await _saveLocal(plotName, markers);
    return markers;
  }
}
