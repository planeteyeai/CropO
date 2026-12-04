import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../config/app_env.dart';
import 'api_response_cache.dart';

/// Cascading Maharashtra admin lists + selected-level GeoJSON outline.
///
/// Use `/districts/list`, `/subdistricts/list`, `/villages/list` for dropdowns.
/// Use `/fetch-boundaries` once per selection to draw the outline — never the
/// bulk `/districts`, `/subdistricts`, or `/villages` polygon dumps.
class AdminBoundaryApi {
  AdminBoundaryApi._();

  static String get _base => AppEnv.adminBoundaryBaseUrl.replaceAll(RegExp(r'/$'), '');

  static const _listTtl = Duration(hours: 6);
  static const _boundaryTtl = Duration(hours: 2);

  static Uri _uri(String path, [Map<String, String>? query]) {
    final q = <String, String>{};
    if (query != null) {
      for (final e in query.entries) {
        final v = e.value.trim();
        if (v.isNotEmpty) q[e.key] = v;
      }
    }
    return Uri.parse('$_base$path').replace(queryParameters: q.isEmpty ? null : q);
  }

  static Future<Map<String, dynamic>> _getJson(
    String path, {
    Map<String, String>? query,
    required String cacheKey,
    Duration? ttl,
  }) {
    return ApiResponseCache.getOrFetch(cacheKey, () async {
      final res = await http
          .get(
            _uri(path, query),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 45));
      if (res.statusCode == 404) {
        throw const AdminBoundaryNotFound();
      }
      if (res.statusCode == 400) {
        throw AdminBoundaryException(
          'Invalid boundary request (${res.statusCode})',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw AdminBoundaryException(
          'Admin boundary API ${res.statusCode}: ${res.body}',
        );
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        throw const AdminBoundaryException('Unexpected admin boundary response');
      }
      return decoded;
    }, ttl: ttl);
  }

  /// Sorted district name strings from `GET /districts/list`.
  static Future<List<String>> fetchDistricts() async {
    final j = await _getJson(
      '/districts/list',
      cacheKey: 'admin_boundary:districts_list',
      ttl: _listTtl,
    );
    final raw = j['districts'];
    if (raw is! List) return const [];
    final list = raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  /// Subdistrict (taluka) names for [district] from `GET /subdistricts/list`.
  static Future<List<String>> fetchSubdistricts(String district) async {
    final d = district.trim();
    if (d.isEmpty) return const [];
    try {
      final j = await _getJson(
        '/subdistricts/list',
        query: {'district': d},
        cacheKey: 'admin_boundary:subdistricts:$d',
        ttl: _listTtl,
      );
      final raw = j['subdistricts'];
      if (raw is! List) return const [];
      final list = raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return list;
    } on AdminBoundaryNotFound {
      ApiResponseCache.invalidate('admin_boundary:subdistricts:$d');
      return const [];
    }
  }

  /// Village names for [subdistrict] from `GET /villages/list` (no district).
  static Future<List<String>> fetchVillages(String subdistrict) async {
    final s = subdistrict.trim();
    if (s.isEmpty) return const [];
    try {
      final j = await _getJson(
        '/villages/list',
        query: {'subdistrict': s},
        cacheKey: 'admin_boundary:villages:$s',
        ttl: _listTtl,
      );
      final raw = j['villages'];
      if (raw is! List) return const [];
      final list = raw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return list;
    } on AdminBoundaryNotFound {
      ApiResponseCache.invalidate('admin_boundary:villages:$s');
      return const [];
    }
  }

  /// Outline for the deepest selection. Returns `null` on 404 (clear outline).
  static Future<AdminBoundaryResult?> fetchBoundaries({
    required String district,
    String? subdistrict,
    String? village,
  }) async {
    final d = district.trim();
    if (d.isEmpty) return null;
    final sd = subdistrict?.trim() ?? '';
    final v = village?.trim() ?? '';
    if (v.isNotEmpty && sd.isEmpty) {
      throw const AdminBoundaryException(
        'Village requires a subdistrict',
      );
    }

    final query = <String, String>{
      'district': d,
      if (sd.isNotEmpty) 'subdistrict': sd,
      if (v.isNotEmpty) 'village': v,
    };
    final cacheKey =
        'admin_boundary:geom:$d|${sd.isEmpty ? '-' : sd}|${v.isEmpty ? '-' : v}';

    try {
      final j = await _getJson(
        '/fetch-boundaries',
        query: query,
        cacheKey: cacheKey,
        ttl: _boundaryTtl,
      );
      return AdminBoundaryResult.fromJson(j);
    } on AdminBoundaryNotFound {
      // Spec: do not cache 404s — drop any partial store and clear outline.
      ApiResponseCache.invalidate(cacheKey);
      return null;
    }
  }
}

class AdminBoundaryException implements Exception {
  final String message;
  const AdminBoundaryException(this.message);
  @override
  String toString() => message;
}

class AdminBoundaryNotFound implements Exception {
  const AdminBoundaryNotFound();
}

/// Parsed `/fetch-boundaries` response for map drawing.
class AdminBoundaryResult {
  final String label;
  final double? areaHa;
  final List<List<LatLng>> outerRings;
  final Map<String, dynamic>? geometry;

  const AdminBoundaryResult({
    required this.label,
    required this.outerRings,
    this.areaHa,
    this.geometry,
  });

  factory AdminBoundaryResult.fromJson(Map<String, dynamic> j) {
    final geom = j['geometry'];
    Map<String, dynamic>? geometryMap;
    if (geom is Map<String, dynamic>) {
      geometryMap = geom;
    }

    final rings = geometryMap != null
        ? geoJsonToOuterRings(geometryMap)
        : const <List<LatLng>>[];

    var area = (j['area_ha'] as num?)?.toDouble();
    if (area != null && area > 1000000) {
      // Spec: some fallbacks return m² — convert to hectares.
      area = area / 10000.0;
    }

    final label = (j['village_name'] ??
            j['subdistrict'] ??
            j['district'] ??
            'Boundary')
        .toString();

    return AdminBoundaryResult(
      label: label,
      areaHa: area,
      outerRings: rings,
      geometry: geometryMap,
    );
  }
}

/// Convert GeoJSON Polygon / MultiPolygon (`[lng, lat]`) to flutter_map rings
/// (`LatLng(lat, lng)`). Only outer rings — holes ignored for framing.
List<List<LatLng>> geoJsonToOuterRings(Map<String, dynamic> geometry) {
  final type = (geometry['type'] ?? '').toString();
  final coords = geometry['coordinates'];
  if (coords is! List) return const [];

  if (type == 'Polygon') {
    return [_ringToLatLng(coords.isNotEmpty ? coords.first : const [])];
  }
  if (type == 'MultiPolygon') {
    final out = <List<LatLng>>[];
    for (final poly in coords) {
      if (poly is! List || poly.isEmpty) continue;
      final outer = poly.first;
      final ring = _ringToLatLng(outer);
      if (ring.length >= 3) out.add(ring);
    }
    return out;
  }
  return const [];
}

List<LatLng> _ringToLatLng(dynamic ring) {
  if (ring is! List) return const [];
  final pts = <LatLng>[];
  for (final c in ring) {
    if (c is! List || c.length < 2) continue;
    final lng = (c[0] as num?)?.toDouble();
    final lat = (c[1] as num?)?.toDouble();
    if (lat == null || lng == null) continue;
    pts.add(LatLng(lat, lng));
  }
  return pts;
}
