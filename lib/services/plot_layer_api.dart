import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import '../config/app_env.dart';
import 'api_response_cache.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  HOTSPOT DETECTOR
//
//  Given a tile URL template (e.g. https://…/tiles/{z}/{x}/{y}) and a
//  polygon bounding box, this class:
//    1. Computes which tiles cover the polygon at zoom 14
//    2. Fetches each tile PNG from the server
//    3. Decodes pixel data via dart:ui Image API
//    4. Finds the pixel with the highest red-channel intensity
//       (red = high risk in pest/water heatmaps)
//    5. Converts that pixel's tile+offset back to lat/lng
//    6. Returns the exact geographic coordinate of the hotspot
//
//  Why z=14: good balance — each tile covers ~2.4 km² at the equator,
//  small plots typically fit in 1–4 tiles, fast to fetch and decode.
// ═══════════════════════════════════════════════════════════════════════════

class HotspotDetector {
  static const int _zoom = 14;
  static const int _tileSize = 256;

  /// Find the lat/lng of the hottest pixel in the heatmap tiles
  /// covering [polygon].  Returns null if tiles are unavailable or
  /// all pixels are transparent/black (no signal).
  static Future<_HotspotResult?> findHotspot({
    required String tileUrlTemplate,
    required List<List<double>> polygon, // [[lat,lng],...]
    int zoom = _zoom,
  }) async {
    if (tileUrlTemplate.isEmpty || polygon.isEmpty) return null;

    try {
      // ── 1. Compute bounding tile range ───────────────────────────
      final lats = polygon.map((p) => p[0]).toList();
      final lngs = polygon.map((p) => p[1]).toList();
      final minLat = lats.reduce((a, b) => a < b ? a : b);
      final maxLat = lats.reduce((a, b) => a > b ? a : b);
      final minLng = lngs.reduce((a, b) => a < b ? a : b);
      final maxLng = lngs.reduce((a, b) => a > b ? a : b);

      final tileMin = _latLngToTile(maxLat, minLng, zoom); // top-left  tile
      final tileMax = _latLngToTile(minLat, maxLng, zoom); // bot-right tile

      // Safety: cap at 16 tiles to avoid flooding the server
      final xCount = (tileMax.x - tileMin.x + 1).clamp(1, 4);
      final yCount = (tileMax.y - tileMin.y + 1).clamp(1, 4);

      _BestPixel? best;

      // ── 2. Fetch and scan each tile ───────────────────────────────
      for (int tx = tileMin.x; tx <= tileMin.x + xCount - 1; tx++) {
        for (int ty = tileMin.y; ty <= tileMin.y + yCount - 1; ty++) {
          final url = tileUrlTemplate
              .replaceAll('{z}', zoom.toString())
              .replaceAll('{x}', tx.toString())
              .replaceAll('{y}', ty.toString());

          try {
            final pxBest = await _scanTile(url, tx, ty, zoom);
            if (pxBest != null) {
              if (best == null || pxBest.intensity > best.intensity) {
                best = pxBest;
              }
            }
          } catch (e) {
            dev.log('HotspotDetector: tile $url error: $e');
          }
        }
      }

      if (best == null) return null;

      return _HotspotResult(
        lat: best.lat,
        lng: best.lng,
        intensity: best.intensity,
      );
    } catch (e) {
      dev.log('HotspotDetector.findHotspot error: $e');
      return null;
    }
  }

  /// Fetch one tile PNG, decode pixels, return the pixel with highest
  /// red-channel value (risk heatmaps encode risk as red intensity).
  static Future<_BestPixel?> _scanTile(
      String url, int tileX, int tileY, int zoom) async {
    final resp = await http.get(Uri.parse(url))
        .timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) return null;

    final bytes = resp.bodyBytes;
    if (bytes.isEmpty) return null;

    // Decode PNG via dart:ui (works on all platforms without image package)
    final codec     = await ui.instantiateImageCodec(bytes);
    final frame     = await codec.getNextFrame();
    final img       = frame.image;
    final byteData  = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (byteData == null) return null;

    final width  = img.width;
    final height = img.height;
    final pixels = byteData.buffer.asUint8List();

    int bestR = 0, bestPx = 0, bestPy = 0;

    for (int py = 0; py < height; py++) {
      for (int px = 0; px < width; px++) {
        final idx   = (py * width + px) * 4;
        final r     = pixels[idx];     // red
        final g     = pixels[idx + 1]; // green
        final b     = pixels[idx + 2]; // blue
        final a     = pixels[idx + 3]; // alpha

        if (a < 30) continue; // skip transparent pixels

        // Risk score: high red + low green + low blue = hotspot
        // This matches typical red-orange heatmap palettes
        final score = r - (g ~/ 2) - (b ~/ 3);
        if (score > bestR) {
          bestR  = score;
          bestPx = px;
          bestPy = py;
        }
      }
    }

    if (bestR < 30) return null; // no significant signal

    // ── Convert pixel offset to lat/lng ──────────────────────────────
    final lat = _pixelToLat(tileY, bestPy, height, zoom);
    final lng = _pixelToLng(tileX, bestPx, width,  zoom);

    return _BestPixel(lat: lat, lng: lng, intensity: bestR.toDouble());
  }

  static _TileXY _latLngToTile(double lat, double lng, int z) {
    final n    = 1 << z;
    final x    = ((lng + 180.0) / 360.0 * n).floor();
    final latR = lat * math.pi / 180.0;
    final y    = ((1.0 - math.log(math.tan(latR) + 1.0 / math.cos(latR)) / math.pi)
                  / 2.0 * n).floor();
    return _TileXY(x.clamp(0, n - 1), y.clamp(0, n - 1));
  }

  static double _pixelToLat(int tileY, int py, int tileH, int z) {
    final n     = 1 << z;
    final yFrac = (tileY + py / tileH) / n;
    final latR  = math.pi - 2 * math.pi * yFrac;
    return 180.0 / math.pi *
        (math.pi / 2 - 2 * math.atan(math.exp(-latR)));
  }

  static double _pixelToLng(int tileX, int px, int tileW, int z) {
    final n = 1 << z;
    return (tileX + px / tileW) / n * 360.0 - 180.0;
  }
}

class _TileXY { final int x, y; const _TileXY(this.x, this.y); }

class _BestPixel {
  final double lat, lng, intensity;
  const _BestPixel({required this.lat, required this.lng, required this.intensity});
}

class _HotspotResult {
  final double lat, lng, intensity;
  const _HotspotResult({required this.lat, required this.lng, required this.intensity});
}


// ═══════════════════════════════════════════════════════════════════════════
//  SOIL MOISTURE API  — GET /soil-moisture/{plot_name}
//  Returns a 7-day stack from the SAR Index Mapping Railway API.
// ═══════════════════════════════════════════════════════════════════════════

class SoilMoistureApi {
  static String get baseUrl => AppEnv.plotLayerBaseUrl;

  static String _key(String plotName) => 'soil_moisture:${plotName.trim()}';

  static void clearCache([String? plotName]) {
    if (plotName == null) {
      ApiResponseCache.invalidatePrefix('soil_moisture:');
      return;
    }
    ApiResponseCache.invalidate(_key(plotName));
  }

  static bool hasCached(String plotName) =>
      ApiResponseCache.contains(_key(plotName));

  static SoilMoistureResult? peek(String plotName) =>
      ApiResponseCache.peek<SoilMoistureResult>(_key(plotName.trim()));

  /// Fetches soil moisture stack for [plotName].
  /// Endpoint (preferred): GET {baseUrl}/irrigation-and-soil-moisture?plot_name={plotName}
  /// Fallback:             GET {baseUrl}/soil-moisture/{plotName}
  static Future<SoilMoistureResult> fetch(String plotName) async {
    final p = plotName.trim();
    if (p.isEmpty) {
      throw const SoilMoistureApiException('plot_name is empty');
    }
    return ApiResponseCache.getOrFetch(_key(p), () => _fetchUncached(p));
  }

  static Future<SoilMoistureResult> _fetchUncached(String plotName) async {
    // Preferred Railway endpoint, per its documented spec: plot_name is a
    // PATH parameter here, not a query parameter — GET
    // /irrigation-and-soil-moisture/{plot_name}. This used to be called
    // as .../irrigation-and-soil-moisture?plot_name=X, which the real
    // endpoint 404s on (it only recognises the path form), silently
    // falling back to the legacy endpoint on every single call.
    final preferred = Uri.parse(
        '$baseUrl/irrigation-and-soil-moisture/${Uri.encodeComponent(plotName)}');

    http.Response r;
    try {
      r = await http
          .get(preferred, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 30));
    } catch (e) {
      // If preferred endpoint fails at network level, try legacy endpoint once.
      return _fetchLegacy(plotName);
    }

    // If server doesn't expose preferred endpoint, fall back.
    if (r.statusCode == 404 || r.statusCode == 405) {
      return _fetchLegacy(plotName);
    }

    if (r.statusCode != 200) {
      throw SoilMoistureApiException(
        'HTTP ${r.statusCode}: ${r.body.length > 200 ? r.body.substring(0, 200) : r.body}',
      );
    }

    final decoded = jsonDecode(r.body);
    if (decoded is! Map<String, dynamic>) {
      throw const SoilMoistureApiException('Invalid JSON — expected object');
    }
    final preferredResult = SoilMoistureResult.fromJson(decoded);

    // The preferred endpoint doesn't include lat/lng. Some parts of the app
    // (alerts/map popups) expect coordinates, so we opportunistically enrich
    // them from the legacy endpoint when missing.
    if (preferredResult.latitude == 0.0 && preferredResult.longitude == 0.0) {
      try {
        final legacy = await ApiResponseCache.getOrFetch(
          'soil_moisture_legacy:${plotName.trim()}',
          () => _fetchLegacy(plotName),
        );
        return SoilMoistureResult(
          plotName: preferredResult.plotName.isNotEmpty
              ? preferredResult.plotName
              : legacy.plotName,
          latitude: legacy.latitude,
          longitude: legacy.longitude,
          stack: preferredResult.stack.isNotEmpty
              ? preferredResult.stack
              : legacy.stack,
        );
      } catch (_) {
        // If legacy fails, still return preferredResult (has uncapped moisture).
      }
    }

    return preferredResult;
  }

  static Future<SoilMoistureResult> _fetchLegacy(String plotName) async {
    final uri = Uri.parse('$baseUrl/soil-moisture/$plotName');
    late http.Response r;
    try {
      r = await http
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 30));
    } catch (e) {
      throw SoilMoistureApiException('Network error: $e');
    }
    if (r.statusCode != 200) {
      throw SoilMoistureApiException(
        'HTTP ${r.statusCode}: ${r.body.length > 200 ? r.body.substring(0, 200) : r.body}',
      );
    }
    final decoded = jsonDecode(r.body);
    if (decoded is! Map<String, dynamic>) {
      throw const SoilMoistureApiException('Invalid JSON — expected object');
    }
    return SoilMoistureResult.fromJson(decoded);
  }
}

class SoilMoistureApiException implements Exception {
  final String message;
  const SoilMoistureApiException(this.message);
  @override
  String toString() => message;
}

/// One day entry in the soil moisture stack.
class SoilMoistureDay {
  final String day;          // "2026-03-30"
  final double soilMoisture; // percentage 0–100
  final double rainfallMm;   // mm yesterday
  final double etMeanMm;     // evapotranspiration mm yesterday

  const SoilMoistureDay({
    required this.day,
    required this.soilMoisture,
    required this.rainfallMm,
    required this.etMeanMm,
  });

  /// Supports both legacy `/soil-moisture/{plot}` payloads and the newer
  /// `/irrigation-and-soil-moisture?plot_name=...` time_series entries.
  factory SoilMoistureDay.fromJson(Map<String, dynamic> j) => SoilMoistureDay(
    day: (j['day'] as String?) ?? (j['date'] as String?) ?? '',
    // Prefer "uncapped" if present (this is what the user asked to display).
    soilMoisture: (j['soil_moisture_uncapped'] as num?)?.toDouble()
        ?? (j['soil_moisture'] as num?)?.toDouble()
        ?? (j['soil_moisture_capped'] as num?)?.toDouble()
        ?? 0.0,
    rainfallMm: (j['rainfall_mm_yesterday'] as num?)?.toDouble() ?? 0.0,
    etMeanMm: (j['et_mean_mm_yesterday'] as num?)?.toDouble()
        ?? (j['eto'] as num?)?.toDouble()
        ?? (j['et_adj'] as num?)?.toDouble()
        ?? 0.0,
  );

  /// Short label for X-axis: "30/3"
  String get shortLabel {
    final parts = day.split('-');
    if (parts.length < 3) return day;
    return '${parts[2]}/${parts[1]}';
  }
}

/// Full API response.
class SoilMoistureResult {
  final String plotName;
  final double latitude;
  final double longitude;
  final List<SoilMoistureDay> stack;

  const SoilMoistureResult({
    required this.plotName,
    required this.latitude,
    required this.longitude,
    required this.stack,
  });

  factory SoilMoistureResult.fromJson(Map<String, dynamic> j) {
    List<SoilMoistureDay> stack = const <SoilMoistureDay>[];

    // New endpoint shape:
    //   { plot_name, start_date, end_date, final_soil_moisture_uncapped, time_series: [...] }
    final ts = j['time_series'];
    if (ts is List) {
      stack = ts
          .whereType<Map<String, dynamic>>()
          .map(SoilMoistureDay.fromJson)
          .toList();
    } else {
      // Legacy endpoint shape:
      //   { plot_name, latitude, longitude, soil_moisture_stack: [...] }
      final rawStack = j['soil_moisture_stack'];
      stack = (rawStack is List)
          ? rawStack
              .whereType<Map<String, dynamic>>()
              .map(SoilMoistureDay.fromJson)
              .toList()
          : <SoilMoistureDay>[];
    }

    return SoilMoistureResult(
      plotName:  (j['plot_name'] as String?) ?? '',
      latitude:  (j['latitude']  as num?)?.toDouble() ?? 0.0,
      longitude: (j['longitude'] as num?)?.toDouble() ?? 0.0,
      stack:     stack,
    );
  }

  double get avgMoisture =>
      stack.isEmpty ? 0.0 : stack.map((d) => d.soilMoisture).reduce((a, b) => a + b) / stack.length;
}

/// Railway CropEye analysis APIs → GeoJSON FeatureCollection with `tile_url`
/// on the first feature's properties.
class PlotLayerApi {
  static String get baseUrl => AppEnv.plotLayerBaseUrl;

  /// Leaflet-style `{z}/{x}/{y}` template from API `features[0].properties.tile_url`.
  static String normalizeGeeTileUrl(String template) {
    var t = template.trim();
    if (t.isEmpty) return t;
    t = t
        .replaceAll('{Z}', '{z}')
        .replaceAll('{X}', '{x}')
        .replaceAll('{Y}', '{y}');
    return t;
  }

  /// Same as the HTML test page: `features[0].properties.tile_url`.
  static String? tileUrlFromGeoJson(Map<String, dynamic> json) {
    final feats = json['features'];
    if (feats is! List || feats.isEmpty) return null;
    final f0 = feats.first;
    if (f0 is! Map<String, dynamic>) return null;
    final props = f0['properties'];
    if (props is! Map<String, dynamic>) return null;
    final u = props['tile_url'];
    if (u is! String || u.isEmpty) return null;
    return normalizeGeeTileUrl(u);
  }

  /// AOI bounds from `features[0].geometry` — used to `fitBounds` like Leaflet.
  static LatLngBounds? boundsFromGeoJson(Map<String, dynamic> json) {
    final feats = json['features'];
    if (feats is! List || feats.isEmpty) return null;
    final f0 = feats.first;
    if (f0 is! Map<String, dynamic>) return null;
    return boundsFromGeometry(f0['geometry']);
  }

  static LatLngBounds? boundsFromGeometry(dynamic geometry) {
    if (geometry is! Map<String, dynamic>) return null;
    final type = geometry['type'] as String?;
    final coords = geometry['coordinates'];
    final points = <LatLng>[];

    void addRing(List ring) {
      for (final pt in ring) {
        if (pt is List && pt.length >= 2) {
          points.add(LatLng(
            (pt[1] as num).toDouble(),
            (pt[0] as num).toDouble(),
          ));
        }
      }
    }

    if (type == 'Polygon' && coords is List && coords.isNotEmpty) {
      final ring = coords.first;
      if (ring is List) addRing(ring);
    } else if (type == 'MultiPolygon' && coords is List) {
      for (final poly in coords) {
        if (poly is List && poly.isNotEmpty && poly.first is List) {
          addRing(poly.first as List);
        }
      }
    } else if (type == 'Point' && coords is List && coords.length >= 2) {
      points.add(LatLng(
        (coords[1] as num).toDouble(),
        (coords[0] as num).toDouble(),
      ));
    }

    if (points.isEmpty) return null;
    return LatLngBounds.fromPoints(points);
  }

  static String _layerKey(String kind, String plotName) =>
      'plot_layer:$kind:${plotName.trim()}';

  static PlotLayerResponse? peekLayer(String kind, String plotName) =>
      ApiResponseCache.peek<PlotLayerResponse>(
        _layerKey(kind, plotName.trim()),
      );

  static PlotLayerResponse? peekGrowth(String plotName) =>
      peekLayer('growth', plotName);

  static PlotLayerResponse? peekWater(String plotName) =>
      peekLayer('water', plotName);

  static PlotLayerResponse? peekSoil(String plotName, String endDate) =>
      peekLayer('soil:$endDate', plotName);

  static PlotLayerResponse? peekPest(String plotName, String endDate) =>
      peekLayer('pest:$endDate', plotName);

  static Future<PlotLayerResponse> fetchGrowth(String plotName) =>
      _cachedFetch('growth', plotName, () =>
          _fetch('/analyze_Growth', {'plot_name': plotName},
              timeout: const Duration(seconds: 60)));

  static Future<PlotLayerResponse> fetchWater(String plotName) =>
      _cachedFetch('water', plotName, () =>
          _fetch('/wateruptake', {'plot_name': plotName},
              timeout: const Duration(seconds: 60)));

  static Future<PlotLayerResponse> fetchSoil(
          String plotName, String endDate) =>
      _cachedFetch('soil:$endDate', plotName, () =>
          _fetch('/SoilMoisture', {'plot_name': plotName, 'end_date': endDate},
              timeout: const Duration(seconds: 90),
              retries: 1));

  static Future<PlotLayerResponse> fetchPest(
          String plotName, String endDate) =>
      _cachedFetch('pest:$endDate', plotName, () =>
          _fetch('/pest-detection', {'plot_name': plotName, 'end_date': endDate},
              timeout: const Duration(seconds: 150),
              retries: 1));

  static Future<PlotLayerResponse> _cachedFetch(
    String kind,
    String plotName,
    Future<PlotLayerResponse> Function() load,
  ) =>
      ApiResponseCache.getOrFetch(_layerKey(kind, plotName), load);

  static void clearCache([String? plotName]) {
    if (plotName == null) {
      ApiResponseCache.invalidatePrefix('plot_layer:');
      return;
    }
    final p = plotName.trim();
    ApiResponseCache.invalidateWhere((k) => k.endsWith(':$p'));
  }

  /// True when all four FARM STATUS layer responses are cached.
  static bool hasFarmStatusCache(String plotName, [String? endDate]) {
    final p = plotName.trim();
    if (p.isEmpty) return false;
    final d = endDate ?? DateTime.now().toIso8601String().split('T').first;
    return ApiResponseCache.contains(_layerKey('growth', p)) &&
        ApiResponseCache.contains(_layerKey('water', p)) &&
        ApiResponseCache.contains(_layerKey('soil:$d', p)) &&
        ApiResponseCache.contains(_layerKey('pest:$d', p));
  }

  /// @deprecated Use [hasFarmStatusCache].
  static bool hasWarmCache(String plotName, [String? endDate]) =>
      hasFarmStatusCache(plotName, endDate);

  static const _acceptJson = {'Accept': 'application/json'};
  static const _jsonHeaders = {
    'Accept':       'application/json',
    'Content-Type': 'application/json',
  };

  /// FastAPI declares plot_name as a Query param → must be in the URL.
  /// The server rejects GET (405) but accepts POST with query params in URL.
  /// Pest/Soil endpoints can take 60–120s while Earth Engine processes tiles.
  static Future<PlotLayerResponse> _fetch(
    String path,
    Map<String, String> fields, {
    Duration timeout = const Duration(seconds: 60),
    int retries = 0,
  }) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: fields);
    dev.log('PlotLayerApi POST $uri (timeout ${timeout.inSeconds}s)');

    Object? lastError;
    for (var attempt = 0; attempt <= retries; attempt++) {
      if (attempt > 0) {
        dev.log('PlotLayerApi retry $attempt for $path');
        await Future.delayed(Duration(seconds: attempt * 3));
      }
      try {
        final r = await http
            .post(uri, headers: _acceptJson, body: '')
            .timeout(timeout);

        if (r.statusCode != 200) {
          throw PlotLayerApiException(
              'HTTP ${r.statusCode}: ${r.body.length > 200 ? r.body.substring(0, 200) : r.body}');
        }
        final decoded = jsonDecode(r.body);
        if (decoded is! Map<String, dynamic>) {
          throw const PlotLayerApiException('Invalid JSON (expected object)');
        }
        final res = PlotLayerResponse.fromJson(decoded);
        if (res.tileUrl == null || res.tileUrl!.isEmpty) {
          throw const PlotLayerApiException('No tile_url in API response');
        }
        return res;
      } on TimeoutException {
        lastError = PlotLayerApiException(
          'Analysis timed out after ${timeout.inSeconds}s. '
          'Satellite processing can take 1–2 minutes — please try again.',
        );
      } catch (e) {
        if (e is PlotLayerApiException) {
          lastError = e;
        } else {
          final msg = e.toString();
          if (msg.contains('ClientFailed') ||
              msg.contains('Failed to fetch') ||
              msg.contains('SocketException') ||
              msg.contains('XMLHttpRequest')) {
            lastError = const PlotLayerApiException(
              'Network error while fetching layer data. '
              'Check your internet connection and try again.',
            );
          } else {
            lastError = PlotLayerApiException('Request failed: $e');
          }
        }
      }
    }
    throw lastError ?? const PlotLayerApiException('Request failed');
  }

  /// Call this to dump the raw pest API response for debugging hotspot location
  static Future<void> debugPestResponse(String plotName, String endDate) async {
    try {
      final uri = Uri.parse('$baseUrl/pest-detection')
          .replace(queryParameters: {'plot_name': plotName, 'end_date': endDate});
      final r = await http.post(uri, headers: _acceptJson)
          .timeout(const Duration(seconds: 45));
      final decoded = jsonDecode(r.body);
      dev.log('=== PEST API RAW RESPONSE ===');
      dev.log('Top-level keys: ${(decoded as Map).keys.toList()}');
      dev.log('pixel_summary: ${decoded['pixel_summary']}');
      final feats = decoded['features'] as List?;
      if (feats != null && feats.isNotEmpty) {
        dev.log('features[0] keys: ${(feats[0] as Map).keys.toList()}');
        dev.log('features[0].properties: ${feats[0]['properties']}');
        dev.log('features[0].geometry.type: ${feats[0]['geometry']?['type']}');
        dev.log('features[0].geometry.coordinates (first 2): ${(feats[0]['geometry']?['coordinates'] as List?)?.take(2).toList()}');
      }
      dev.log('Full response (first 2000 chars): ${r.body.substring(0, r.body.length.clamp(0, 2000))}');
    } catch (e) {
      dev.log('debugPestResponse error: $e');
    }
  }
}

class PlotLayerApiException implements Exception {
  final String message;
  const PlotLayerApiException(this.message);

  @override
  String toString() => message;
}

// ═══════════════════════════════════════════════════════════════════════════
//  ET COMPUTE API — POST /plots/{plot}/compute-et/
//  Cached 30 minutes (server updates ~hourly).
// ═══════════════════════════════════════════════════════════════════════════

class EtHourPoint {
  final int hour;
  final double etMm;
  const EtHourPoint(this.hour, this.etMm);
}

class EtComputeResult {
  final double? etMmPerDay;
  final List<EtHourPoint> hourly;
  const EtComputeResult({this.etMmPerDay, this.hourly = const []});
}

class EtComputeApi {
  EtComputeApi._();

  static String get baseUrl => AppEnv.plotLayerBaseUrl;
  static const Duration cacheTtl = Duration(minutes: 30);

  static String _key(String plotName) {
    final today = DateTime.now().toIso8601String().split('T').first;
    return 'compute_et:${plotName.trim()}:$today';
  }

  static EtComputeResult? peek(String plotName) =>
      ApiResponseCache.peek<EtComputeResult>(_key(plotName));

  static void clearCache([String? plotName]) {
    if (plotName == null) {
      ApiResponseCache.invalidatePrefix('compute_et:');
      return;
    }
    ApiResponseCache.invalidateWhere((k) => k.startsWith('compute_et:${plotName.trim()}:'));
  }

  static Future<EtComputeResult> fetch(String plotName, {bool force = false}) {
    final p = plotName.trim();
    if (p.isEmpty) {
      return Future.value(const EtComputeResult());
    }
    return ApiResponseCache.getOrFetch(
      _key(p),
      () => _fetchUncached(p),
      ttl: cacheTtl,
      force: force,
    );
  }

  static Future<EtComputeResult> _fetchUncached(String plotName) async {
    final today = DateTime.now().toIso8601String().split('T').first;
    final uri = Uri.parse('$baseUrl/plots/$plotName/compute-et/').replace(
      queryParameters: {'start_date': today, 'end_date': today},
    );

    final r = await http
        .post(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 30));

    if (r.statusCode != 200) {
      throw EtComputeApiException('HTTP ${r.statusCode}: ${r.body}');
    }

    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const EtComputeApiException('Invalid JSON');
    }

    final daily = (j['ET_mean_mm_per_day'] as num?)?.toDouble();
    final rawHourly = j['hourly_records_et'] as List?;
    final hours = <EtHourPoint>[];
    if (rawHourly != null) {
      for (final entry in rawHourly) {
        if (entry is! Map) continue;
        final timeStr = entry['time'] as String? ?? '';
        final val =
            (entry['et0_fao_evapotranspiration'] as num?)?.toDouble() ?? 0.0;
        final parts = timeStr.split('T');
        var hour = 0;
        if (parts.length >= 2) {
          hour = int.tryParse(parts[1].split(':')[0]) ?? 0;
        }
        hours.add(EtHourPoint(hour, val));
      }
    }
    return EtComputeResult(etMmPerDay: daily, hourly: hours);
  }
}

class EtComputeApiException implements Exception {
  final String message;
  const EtComputeApiException(this.message);
  @override
  String toString() => message;
}

// ═══════════════════════════════════════════════════════════════════════════
//  WATER REMAIN API — GET /water-remain-per-day?plot_name=...
//  Returns today's water_remain_liters from the latest time_series entry.
// ═══════════════════════════════════════════════════════════════════════════

class WaterRemainApi {
  static String get baseUrl => AppEnv.plotLayerBaseUrl;

  static String _key(String plotName) => 'water_remain:${plotName.trim()}';

  static void clearCache([String? plotName]) {
    if (plotName == null) {
      ApiResponseCache.invalidatePrefix('water_remain:');
      return;
    }
    ApiResponseCache.invalidate(_key(plotName));
  }

  static Future<double> fetchLiters({required String plotName}) async {
    final p = plotName.trim();
    return ApiResponseCache.getOrFetch(_key(p), () => _fetchLitersUncached(p));
  }

  static double? _parseLiters(dynamic v) =>
      (v is num) ? v.toDouble() : double.tryParse('$v');

  static double? _litersFromTimeSeries(List<dynamic> ts) {
    Map<String, dynamic>? last;
    for (int i = ts.length - 1; i >= 0; i--) {
      final item = ts[i];
      if (item is Map<String, dynamic>) {
        last = item;
        break;
      }
    }
    return _parseLiters(last?['water_remain_liters']);
  }

  static Future<double> _fetchLitersUncached(String p) async {
    // Preferred: GET /water-remain-per-day?plot_name=29
    final preferred = Uri.parse('$baseUrl/water-remain-per-day')
        .replace(queryParameters: {'plot_name': p});
    try {
      final r = await http
          .get(preferred, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 60));
      if (r.statusCode == 404 || r.statusCode == 405) {
        return _fetchLegacy(p);
      }
      if (r.statusCode != 200) {
        throw WaterRemainApiException('HTTP ${r.statusCode}: ${r.body}');
      }
      final decoded = jsonDecode(r.body);
      if (decoded is! Map<String, dynamic>) {
        throw const WaterRemainApiException('Invalid JSON');
      }

      final ts = decoded['time_series'];
      if (ts is List && ts.isNotEmpty) {
        final liters = _litersFromTimeSeries(ts);
        if (liters != null) return liters;
      }

      final topLevel = _parseLiters(decoded['total_water_remain_liters'])
          ?? _parseLiters(decoded['water_remain_liters']);
      if (topLevel != null) return topLevel;

      throw const WaterRemainApiException('Missing water_remain_liters');
    } catch (e) {
      if (e is WaterRemainApiException) rethrow;
      return _fetchLegacy(p);
    }
  }

  static Future<double> _fetchLegacy(String p) async {
    final uri = Uri.parse('$baseUrl/water-remain')
        .replace(queryParameters: {'plot_name': p});
    try {
      final r = await http
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 60));
      if (r.statusCode != 200) {
        throw WaterRemainApiException('HTTP ${r.statusCode}: ${r.body}');
      }
      final decoded = jsonDecode(r.body);
      if (decoded is! Map<String, dynamic>) {
        throw const WaterRemainApiException('Invalid JSON');
      }
      final d = (decoded['data'] ?? decoded['result'] ?? decoded);
      if (d is! Map<String, dynamic>) {
        throw const WaterRemainApiException('Invalid JSON');
      }
      double? liters;

      final ts = d['time_series'];
      if (ts is List && ts.isNotEmpty) {
        Map<String, dynamic>? last;
        for (int i = ts.length - 1; i >= 0; i--) {
          final item = ts[i];
          if (item is Map<String, dynamic>) {
            last = item;
            break;
          }
        }
        final v = last?['water_remain_liters'];
        liters = (v is num) ? v.toDouble() : double.tryParse('$v');
      }

      liters ??= (() {
        final v = d['total_water_remain_liters'];
        return (v is num) ? v.toDouble() : double.tryParse('$v');
      })();

      if (liters == null) {
        throw const WaterRemainApiException('Missing water_remain_liters');
      }
      return liters;
    } catch (e) {
      if (e is WaterRemainApiException) rethrow;
      throw WaterRemainApiException('Network error: $e');
    }
  }
}

class WaterRemainApiException implements Exception {
  final String message;
  const WaterRemainApiException(this.message);
  @override
  String toString() => message;
}

// ═══════════════════════════════════════════════════════════════════════════
//  PIXEL STATUS API  — GET /pixel-status
//  Returns pixel-wise analysis for a specific lat/lng point.
//  API docs: https://cropoappapis.up.railway.app


//  Parameters: lat (required), lon (required), end_date (optional), as_of (optional)
// ═══════════════════════════════════════════════════════════════════════════

class PixelStatusApi {
  static String get baseUrl => AppEnv.plotLayerBaseUrl;

  static String _plotKey(String plotName, String? endDate) {
    final p = plotName.trim();
    if (endDate == null || endDate.isEmpty) {
      return 'pixel_status:plot:$p:grid';
    }
    return 'pixel_status:plot:$p:$endDate';
  }

  static int _gridPixelCount(Map<String, dynamic> decoded) {
    final explicit = decoded['pixel_count'];
    if (explicit is num) return explicit.toInt();
    final pixels = decoded['pixels'];
    if (pixels is List) return pixels.length;
    return explicit == null ? 0 : 1;
  }

  static void _ensureFullGrid(Map<String, dynamic> decoded) {
    if (_gridPixelCount(decoded) >= 2) return;
    throw const PixelStatusApiException(
      'Pixel grid not ready yet (incomplete response). Wait 1–2 min and try again.',
    );
  }

  static String _pointKey(double lat, double lon, String? endDate) {
    final d = endDate ?? DateTime.now().toIso8601String().split('T').first;
    return 'pixel_status:point:${lat.toStringAsFixed(5)}:'
        '${lon.toStringAsFixed(5)}:$d';
  }

  static void clearCache([String? plotName]) {
    if (plotName == null) {
      ApiResponseCache.invalidatePrefix('pixel_status:');
      return;
    }
    final p = plotName.trim();
    ApiResponseCache.invalidateWhere((k) => k.contains(':plot:$p:'));
  }

  static Future<Map<String, dynamic>> _fetchPlotGrid({
    required String plotName,
    String? endDate,
  }) =>
      ApiResponseCache.getOrFetch(
        _plotKey(plotName, endDate),
        () => _fetchPlotGridUncached(plotName: plotName, endDate: endDate),
      );

  /// Load full plot pixel grid — GET /pixel-status?plot_name= only (no lat/lon/end_date).
  static Future<Map<String, dynamic>> loadPlotGrid({
    required String plotName,
    String? endDate,
  }) async {
    final decoded = await _fetchPlotGrid(plotName: plotName, endDate: endDate);
    _ensureFullGrid(decoded);
    return decoded;
  }

  /// Nearest pixel from an in-memory grid (no HTTP).
  static PixelStatusResult pickNearest({
    required Map<String, dynamic> grid,
    required double lat,
    required double lon,
  }) =>
      PixelStatusResult.fromNearestPixelGrid(grid, lat: lat, lon: lon);

  /// Prefetch full pixel grid for a plot (used on field select / login).
  static Future<void> warmPlotGrid({
    required String plotName,
    String? endDate,
  }) async {
    await loadPlotGrid(plotName: plotName, endDate: endDate);
  }

  static bool hasPlotGridCached(String plotName, [String? endDate]) =>
      ApiResponseCache.contains(_plotKey(plotName, endDate));

  /// Fetch pixel-wise status for a specific coordinate.
  /// [lat] and [lon] are required. [endDate] is optional (yyyy-MM-dd).
  static Future<PixelStatusResult> fetch({
    required double lat,
    required double lon,
    String? endDate,
    String? plotName,
  }) async {
    final key = _pointKey(lat, lon, endDate);
    return ApiResponseCache.getOrFetch(key, () async {
      final params = <String, String>{
        'lat': lat.toStringAsFixed(7),
        'lon': lon.toStringAsFixed(7),
      };
      if (endDate != null && endDate.isNotEmpty) params['end_date'] = endDate;

      final uri =
          Uri.parse('$baseUrl/pixel-status').replace(queryParameters: params);
      try {
        final r = await http
            .get(uri, headers: const {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 60));

        if (r.statusCode != 200) {
          if (r.statusCode == 422 &&
              plotName != null &&
              plotName.trim().isNotEmpty) {
            return fetchFromPlot(
              plotName: plotName.trim(),
              lat: lat,
              lon: lon,
              endDate: endDate,
            );
          }
          throw PixelStatusApiException('HTTP ${r.statusCode}: ${r.body}');
        }

        final decoded = jsonDecode(r.body);
        if (decoded is! Map<String, dynamic>) {
          throw const PixelStatusApiException('Invalid JSON');
        }

        if (decoded['pixels'] is List) {
          return PixelStatusResult.fromNearestPixelGrid(
            decoded,
            lat: lat,
            lon: lon,
          );
        }

        return PixelStatusResult.fromJson(decoded);
      } catch (e) {
        if (e is PixelStatusApiException) rethrow;
        throw PixelStatusApiException('Network error: $e');
      }
    });
  }

  /// Fallback: GET /pixel-status?plot_name=... returns a pixel grid.
  /// We select the nearest pixel to [lat]/[lon] and return that as PixelStatusResult.
  static Future<PixelStatusResult> fetchFromPlot({
    required String plotName,
    required double lat,
    required double lon,
    String? endDate,
  }) async {
    final decoded = await _fetchPlotGrid(plotName: plotName, endDate: endDate);
    return PixelStatusResult.fromNearestPixelGrid(decoded, lat: lat, lon: lon);
  }

  static Future<Map<String, dynamic>> _fetchPlotGridUncached({
    required String plotName,
    String? endDate,
  }) async {
    final params = <String, String>{'plot_name': plotName};
    if (endDate != null && endDate.isNotEmpty) params['end_date'] = endDate;
    final uri = Uri.parse('$baseUrl/pixel-status').replace(queryParameters: params);
    // Cold GEE runs can take ~90s; Railway edge may return 502 while the app
    // still warms cache — one retry after a short pause is usually enough.
    const timeout = Duration(seconds: 120);
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        await Future.delayed(const Duration(seconds: 8));
      }
      try {
        final r = await http
            .get(uri, headers: const {'Accept': 'application/json'})
            .timeout(timeout);
        if (r.statusCode == 502 || r.statusCode == 503 || r.statusCode == 504) {
          lastError = PixelStatusApiException(
            'Server busy (HTTP ${r.statusCode}). Satellite data is still loading…',
          );
          continue;
        }
        if (r.statusCode != 200) {
          throw PixelStatusApiException('HTTP ${r.statusCode}: ${r.body}');
        }
        final decoded = jsonDecode(r.body);
        if (decoded is! Map<String, dynamic>) {
          throw const PixelStatusApiException('Invalid JSON');
        }
        _ensureFullGrid(decoded);
        return decoded;
      } on TimeoutException {
        lastError = const PixelStatusApiException(
          'Pixel analysis timed out. First load can take 1–2 minutes — tap again.',
        );
      } catch (e) {
        if (e is PixelStatusApiException) {
          lastError = e;
        } else {
          lastError = PixelStatusApiException('Network error: $e');
        }
      }
    }
    throw lastError is PixelStatusApiException
        ? lastError
        : PixelStatusApiException('Request failed: $lastError');
  }
}

class PixelStatusApiException implements Exception {
  final String message;
  const PixelStatusApiException(this.message);
  @override String toString() => message;
}

/// Result from GET /pixel-status
class PixelStatusResult {
  final double? soilMoisture;      // 0–100 %
  final double? ndvi;              // Normalised Difference Vegetation Index
  final double? waterUptake;       // 0–100 %
  final double? pestRisk;          // 0–1 score
  final double? growthIndex;       // 0–1
  final double? etoMm;             // ET0 (mm) for the day / window (server-defined)
  final double? etoLastTwoHours;   // ET0 (mm) for last 2 hours (if provided)
  final List<Map<String, dynamic>>? etoLastTwoHoursSeries; // hourly list (if provided)
  final String? pixelDate;         // date of the image used
  final String? status;            // e.g. "healthy" / "stressed"
  // New pixel-status API (string classes)
  final String? soilMoistureClass; // e.g. "Excellent" | "Less" | "Adequate"
  final String? waterUptakeClass;  // e.g. "Less" | "Adequate"
  final String? pestDetectionClass;// e.g. "Chewing" | "Healthy"
  final String? growthClass;       // e.g. "Stress" | "Healthy"
  final Map<String, dynamic> raw;

  const PixelStatusResult({
    this.soilMoisture,
    this.ndvi,
    this.waterUptake,
    this.pestRisk,
    this.growthIndex,
    this.etoMm,
    this.etoLastTwoHours,
    this.etoLastTwoHoursSeries,
    this.pixelDate,
    this.status,
    this.soilMoistureClass,
    this.waterUptakeClass,
    this.pestDetectionClass,
    this.growthClass,
    required this.raw,
  });

  factory PixelStatusResult.fromJson(Map<String, dynamic> j) {
    // API may nest under 'data', 'result', or top level — handle all
    final d = (j['data'] ?? j['result'] ?? j) as Map<String, dynamic>;

    // Named 'toNum' (not 'num') to avoid shadowing Dart's built-in num type,
    // which causes "isn't a type" errors in the DDC (web) compiler.
    double? toNum(String key) {
      final v = d[key];
      if (v == null) return null;
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v.trim());
      return null;
    }
    String? str(String key) {
      final v = d[key];
      if (v == null) return null;
      final s = v.toString().trim();
      return s.isEmpty ? null : s;
    }

    Map<String, dynamic>? values;
    final vv = d['values'];
    if (vv is Map<String, dynamic>) values = vv;

    double? numAny(String key) {
      final v = d[key] ?? values?[key];
      if (v == null) return null;
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v.trim());
      return null;
    }

    // Pest risk may be 0–100 or 0–1 — normalise to 0–1
    double? pest = numAny('pest_risk') ?? numAny('pest_score') ?? numAny('pests');
    if (pest != null && pest > 1.0) pest = pest / 100.0;

    double? moisture = numAny('soil_moisture') ?? numAny('moisture') ?? numAny('water_content');
    if (moisture != null && moisture <= 1.0) moisture = moisture * 100.0;

    double? water = numAny('water_uptake') ?? numAny('water') ?? numAny('water_index');
    if (water != null && water <= 1.0) water = water * 100.0;

    // ET is sometimes provided as an hourly series under `values.eto_last_two_hours`
    List<Map<String, dynamic>>? etoSeries;
    double? eto2hSum;
    double? etoLatestHour;
    final rawSeries = values?['eto_last_two_hours'] ?? d['eto_last_two_hours'];
    if (rawSeries is List && rawSeries.isNotEmpty) {
      etoSeries = rawSeries
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      var sum = 0.0;
      for (final e in etoSeries) {
        final mm = e['eto_mm'];
        // Use explicit num cast — local 'num' helper renamed to 'toNum'
        final v = (mm is num) ? (mm).toDouble() : double.tryParse('$mm');
        if (v != null) sum += v;
      }
      eto2hSum = sum;
      final last = etoSeries.isNotEmpty ? etoSeries.last : null;
      if (last != null) {
        final mm = last['eto_mm'];
        etoLatestHour = (mm is num) ? (mm).toDouble() : double.tryParse('$mm');
      }
    }

    return PixelStatusResult(
      soilMoisture: moisture,
      ndvi:         numAny('ndvi') ?? numAny('growth_index'),
      waterUptake:  water,
      pestRisk:     pest,
      growthIndex:  numAny('growth') ?? numAny('canopy'),
      etoMm:        numAny('eto_mm') ?? numAny('eto') ?? numAny('et0_mm') ?? etoLatestHour,
      etoLastTwoHours: numAny('eto_last_two_hours') ?? numAny('eto_last_2_hours') ?? eto2hSum,
      etoLastTwoHoursSeries: etoSeries,
      pixelDate:    str('pixel_date') ??
                   str('date') ??
                   str('growth_image_date') ??
                   str('water_uptake_image_date') ??
                   str('soil_moisture_image_date') ??
                   str('pest_detection_image_date'),
      status:       str('status') ?? str('health'),
      soilMoistureClass: str('soil_moisture'),
      waterUptakeClass:  str('water_uptake'),
      pestDetectionClass:str('pest_detection'),
      growthClass:       str('growth'),
      raw:          j,
    );
  }

  /// For the /pixel-status?plot_name=... response shape which returns `pixels: [...]`.
  /// Picks the nearest pixel to the tapped coordinate.
  factory PixelStatusResult.fromNearestPixelGrid(
    Map<String, dynamic> j, {
    required double lat,
    required double lon,
  }) {
    final pixels = j['pixels'];
    if (pixels is! List || pixels.isEmpty) {
      // Fall back to any top-level classes if present
      return PixelStatusResult.fromJson(j);
    }

    Map<String, dynamic>? best;
    double bestD = double.infinity;

    for (final p in pixels) {
      if (p is! Map) continue;
      final pm = Map<String, dynamic>.from(p);
      final plat = (pm['latitude'] as num?)?.toDouble();
      final plon = (pm['longitude'] as num?)?.toDouble();
      if (plat == null || plon == null) continue;
      final dLat = plat - lat;
      final dLon = plon - lon;
      final d2 = dLat * dLat + dLon * dLon;
      if (d2 < bestD) {
        bestD = d2;
        best = pm;
      }
    }

    if (best == null) return PixelStatusResult.fromJson(j);

    // Merge plot-level metadata + chosen pixel fields
    final merged = Map<String, dynamic>.from(j);
    merged.addAll(best);
    return PixelStatusResult.fromJson(merged);
  }

  /// Human-readable water uptake label
  String get waterLabel {
    // Prefer categorical class from pixel-status API if present
    final c = waterUptakeClass;
    if (c != null) {
      final up = c.toUpperCase();
      if (up.contains('EXCELLENT') || up.contains('ADEQUATE')) return '$c  🟢';
      if (up.contains('LESS') || up.contains('DEFIC')) return '$c  🟡';
      return c;
    }
    if (waterUptake == null) return '--';
    final v = waterUptake!;
    if (v >= 70) return '${v.toStringAsFixed(1)}%  💧 High';
    if (v >= 35) return '${v.toStringAsFixed(1)}%  🟢 ok';
    return '${v.toStringAsFixed(1)}%  🟡 Low';
  }

  /// Human-readable moisture label
  String get moistureLabel {
    // Prefer categorical class from pixel-status API if present
    final c = soilMoistureClass;
    if (c != null) {
      final up = c.toUpperCase();
      if (up.contains('EXCELLENT')) return '$c  🔵';
      if (up.contains('ADEQUATE'))  return '$c  🟢';
      if (up.contains('LESS') || up.contains('DEFIC')) return '$c  🟡';
      return c;
    }
    if (soilMoisture == null) return '--';
    final v = soilMoisture!;
    if (v >= 80) return '${v.toStringAsFixed(1)}%  🔵 High';
    if (v >= 40) return '${v.toStringAsFixed(1)}%  🟢 Good';
    return '${v.toStringAsFixed(1)}%  🟡 Low';
  }

  /// Human-readable pest label
  String get pestLabel {
    // Prefer categorical class from pixel-status API if present
    final c = pestDetectionClass;
    if (c != null) {
      final up = c.toUpperCase();
      if (up.contains('HEALTH')) return '$c  🟢';
      if (up.contains('CHEW') || up.contains('SUCK') || up.contains('FUNGI') || up.contains('WILT')) {
        return '$c  🔴';
      }
      return c;
    }
    if (pestRisk == null) return '--';
    final v = pestRisk!;
    if (v > 0.7) return '${(v * 100).toStringAsFixed(0)}%  🔴 HIGH';
    if (v > 0.4) return '${(v * 100).toStringAsFixed(0)}%  🟡 MOD';
    return '${(v * 100).toStringAsFixed(0)}%  🟢 LOW';
  }

  /// Human-readable NDVI/growth label
  String get growthLabel {
    // Prefer categorical class from pixel-status API if present
    final c = growthClass;
    if (c != null) {
      final up = c.toUpperCase();
      if (up.contains('HEALTH')) return '$c  🌿';
      if (up.contains('MOD'))    return '$c  🌱';
      if (up.contains('STRESS') || up.contains('WEAK')) return '$c  🍂';
      return c;
    }
    if (ndvi == null) return '--';
    final v = ndvi!;
    if (v > 0.6) return '${v.toStringAsFixed(2)}  🌿 Healthy';
    if (v > 0.3) return '${v.toStringAsFixed(2)}  🌱 Moderate';
    return '${v.toStringAsFixed(2)}  🍂 Stressed';
  }

  /// Human-readable ET label (mm). Prefers `eto_mm` if present.
  String get etLabel {
    // Prefer last two hours sum when available (matches API shape for plot mode)
    final v = etoLastTwoHours ?? etoMm;
    if (v == null) return '--';
    return v.toStringAsFixed(1);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  NDVI PER PIXEL API  — GET /ndvi-per-pixel?plot_name=
// ═══════════════════════════════════════════════════════════════════════════

class NdviPerPixelApi {
  static String get baseUrl => AppEnv.plotLayerBaseUrl;

  static String _cacheKey(String plotName) => 'ndvi_per_pixel:plot:${plotName.trim()}';

  static void clearCache([String? plotName]) {
    if (plotName == null) {
      ApiResponseCache.invalidatePrefix('ndvi_per_pixel:');
      return;
    }
    ApiResponseCache.invalidate(_cacheKey(plotName));
  }

  /// Full plot grid — GET /ndvi-per-pixel?plot_name= only.
  static Future<NdviPerPixelResponse> loadPlotGrid({
    required String plotName,
  }) =>
      ApiResponseCache.getOrFetch(
        _cacheKey(plotName),
        () => _fetchUncached(plotName: plotName),
      );

  static Future<NdviPerPixelResponse> _fetchUncached({
    required String plotName,
  }) async {
    final uri = Uri.parse('$baseUrl/ndvi-per-pixel').replace(
      queryParameters: {'plot_name': plotName.trim()},
    );
    const timeout = Duration(seconds: 120);
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) await Future.delayed(const Duration(seconds: 8));
      try {
        final r = await http
            .get(uri, headers: const {'Accept': 'application/json'})
            .timeout(timeout);
        if (r.statusCode == 502 || r.statusCode == 503 || r.statusCode == 504) {
          lastError = NdviPerPixelApiException(
            'Server busy (HTTP ${r.statusCode}). NDVI data is still loading…',
          );
          continue;
        }
        if (r.statusCode != 200) {
          throw NdviPerPixelApiException('HTTP ${r.statusCode}: ${r.body}');
        }
        final decoded = jsonDecode(r.body);
        if (decoded is! Map<String, dynamic>) {
          throw const NdviPerPixelApiException('Invalid JSON');
        }
        final resp = NdviPerPixelResponse.fromJson(decoded);
        if (resp.pixels.length < 2) {
          throw const NdviPerPixelApiException(
            'NDVI grid not ready yet (incomplete response). Try again in a minute.',
          );
        }
        return resp;
      } on TimeoutException {
        lastError = const NdviPerPixelApiException(
          'NDVI analysis timed out. First load can take 1–2 minutes — tap again.',
        );
      } catch (e) {
        if (e is NdviPerPixelApiException) {
          lastError = e;
        } else {
          lastError = NdviPerPixelApiException('Network error: $e');
        }
      }
    }
    throw lastError is NdviPerPixelApiException
        ? lastError
        : NdviPerPixelApiException('Request failed: $lastError');
  }
}

class NdviPerPixelApiException implements Exception {
  final String message;
  const NdviPerPixelApiException(this.message);
  @override
  String toString() => message;
}

class NdviPixel {
  final double latitude;
  final double longitude;
  final double ndvi;

  const NdviPixel({
    required this.latitude,
    required this.longitude,
    required this.ndvi,
  });

  factory NdviPixel.fromJson(Map<String, dynamic> j) => NdviPixel(
        latitude: (j['latitude'] as num).toDouble(),
        longitude: (j['longitude'] as num).toDouble(),
        ndvi: (j['ndvi'] as num).toDouble(),
      );
}

class NdviPerPixelResponse {
  final String plotName;
  final String? startDate;
  final String? endDate;
  final String? sensor;
  final String? imageDate;
  final int? s2ImageCount;
  final int pixelCount;
  final List<NdviPixel> pixels;
  final Map<String, dynamic> raw;

  const NdviPerPixelResponse({
    required this.plotName,
    this.startDate,
    this.endDate,
    this.sensor,
    this.imageDate,
    this.s2ImageCount,
    required this.pixelCount,
    required this.pixels,
    required this.raw,
  });

  factory NdviPerPixelResponse.fromJson(Map<String, dynamic> j) {
    final list = j['pixels'];
    final pixels = <NdviPixel>[];
    if (list is List) {
      for (final item in list) {
        if (item is Map<String, dynamic>) {
          pixels.add(NdviPixel.fromJson(item));
        } else if (item is Map) {
          pixels.add(NdviPixel.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final explicit = j['pixel_count'];
    final count = explicit is num ? explicit.toInt() : pixels.length;
    return NdviPerPixelResponse(
      plotName: j['plot_name']?.toString() ?? '',
      startDate: j['start_date']?.toString(),
      endDate: j['end_date']?.toString(),
      sensor: j['sensor']?.toString(),
      imageDate: j['image_date']?.toString(),
      s2ImageCount: (j['s2_image_count'] as num?)?.toInt(),
      pixelCount: count,
      pixels: pixels,
      raw: j,
    );
  }

  /// Half-width of each grid cell in degrees (from min lat/lon spacing).
  double get halfStepDegrees => _computeHalfStep(pixels);

  static double _computeHalfStep(List<NdviPixel> pixels) {
    if (pixels.length < 2) return 0.000045;
    final lats = pixels.map((p) => p.latitude).toSet().toList()..sort();
    final lons = pixels.map((p) => p.longitude).toSet().toList()..sort();
    var minDLat = 1.0;
    var minDLon = 1.0;
    for (var i = 1; i < lats.length; i++) {
      final d = (lats[i] - lats[i - 1]).abs();
      if (d > 1e-9 && d < minDLat) minDLat = d;
    }
    for (var i = 1; i < lons.length; i++) {
      final d = (lons[i] - lons[i - 1]).abs();
      if (d > 1e-9 && d < minDLon) minDLon = d;
    }
    final step = minDLat < 1.0 && minDLon < 1.0
        ? (minDLat < minDLon ? minDLat : minDLon)
        : 0.00009;
    return step * 0.48;
  }

  double? get meanNdvi {
    if (pixels.isEmpty) return null;
    var sum = 0.0;
    for (final p in pixels) {
      sum += p.ndvi;
    }
    return sum / pixels.length;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  NDMI PER PIXEL API  — GET /ndmi-per-pixel?plot_name=
// ═══════════════════════════════════════════════════════════════════════════

class NdmiPerPixelApi {
  static String get baseUrl => AppEnv.plotLayerBaseUrl;

  static String _cacheKey(String plotName) => 'ndmi_per_pixel:plot:${plotName.trim()}';

  static void clearCache([String? plotName]) {
    if (plotName == null) {
      ApiResponseCache.invalidatePrefix('ndmi_per_pixel:');
      return;
    }
    ApiResponseCache.invalidate(_cacheKey(plotName));
  }

  static Future<NdmiPerPixelResponse> loadPlotGrid({
    required String plotName,
  }) =>
      ApiResponseCache.getOrFetch(
        _cacheKey(plotName),
        () => _fetchUncached(plotName: plotName),
      );

  static Future<NdmiPerPixelResponse> _fetchUncached({
    required String plotName,
  }) async {
    final uri = Uri.parse('$baseUrl/ndmi-per-pixel').replace(
      queryParameters: {'plot_name': plotName.trim()},
    );
    const timeout = Duration(seconds: 120);
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) await Future.delayed(const Duration(seconds: 8));
      try {
        final r = await http
            .get(uri, headers: const {'Accept': 'application/json'})
            .timeout(timeout);
        if (r.statusCode == 502 || r.statusCode == 503 || r.statusCode == 504) {
          lastError = NdmiPerPixelApiException(
            'Server busy (HTTP ${r.statusCode}). NDMI data is still loading…',
          );
          continue;
        }
        if (r.statusCode != 200) {
          throw NdmiPerPixelApiException('HTTP ${r.statusCode}: ${r.body}');
        }
        final decoded = jsonDecode(r.body);
        if (decoded is! Map<String, dynamic>) {
          throw const NdmiPerPixelApiException('Invalid JSON');
        }
        final resp = NdmiPerPixelResponse.fromJson(decoded);
        if (resp.pixels.length < 2) {
          throw const NdmiPerPixelApiException(
            'NDMI grid not ready yet (incomplete response). Try again in a minute.',
          );
        }
        return resp;
      } on TimeoutException {
        lastError = const NdmiPerPixelApiException(
          'NDMI analysis timed out. First load can take 1–2 minutes — tap again.',
        );
      } catch (e) {
        if (e is NdmiPerPixelApiException) {
          lastError = e;
        } else {
          lastError = NdmiPerPixelApiException('Network error: $e');
        }
      }
    }
    throw lastError is NdmiPerPixelApiException
        ? lastError
        : NdmiPerPixelApiException('Request failed: $lastError');
  }
}

class NdmiPerPixelApiException implements Exception {
  final String message;
  const NdmiPerPixelApiException(this.message);
  @override
  String toString() => message;
}

class NdmiPixel {
  final double latitude;
  final double longitude;
  final double ndmi;

  const NdmiPixel({
    required this.latitude,
    required this.longitude,
    required this.ndmi,
  });

  factory NdmiPixel.fromJson(Map<String, dynamic> j) => NdmiPixel(
        latitude: (j['latitude'] as num).toDouble(),
        longitude: (j['longitude'] as num).toDouble(),
        ndmi: (j['ndmi'] as num).toDouble(),
      );
}

class NdmiPerPixelResponse {
  final String plotName;
  final String? startDate;
  final String? endDate;
  final String? sensor;
  final String? imageDate;
  final int? s2ImageCount;
  final int pixelCount;
  final List<NdmiPixel> pixels;
  final Map<String, dynamic> raw;

  const NdmiPerPixelResponse({
    required this.plotName,
    this.startDate,
    this.endDate,
    this.sensor,
    this.imageDate,
    this.s2ImageCount,
    required this.pixelCount,
    required this.pixels,
    required this.raw,
  });

  factory NdmiPerPixelResponse.fromJson(Map<String, dynamic> j) {
    final list = j['pixels'];
    final pixels = <NdmiPixel>[];
    if (list is List) {
      for (final item in list) {
        if (item is Map<String, dynamic>) {
          pixels.add(NdmiPixel.fromJson(item));
        } else if (item is Map) {
          pixels.add(NdmiPixel.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final explicit = j['pixel_count'];
    final count = explicit is num ? explicit.toInt() : pixels.length;
    return NdmiPerPixelResponse(
      plotName: j['plot_name']?.toString() ?? '',
      startDate: j['start_date']?.toString(),
      endDate: j['end_date']?.toString(),
      sensor: j['sensor']?.toString(),
      imageDate: j['image_date']?.toString(),
      s2ImageCount: (j['s2_image_count'] as num?)?.toInt(),
      pixelCount: count,
      pixels: pixels,
      raw: j,
    );
  }

  double get halfStepDegrees => _computeHalfStep(pixels);

  static double _computeHalfStep(List<NdmiPixel> pixels) {
    if (pixels.length < 2) return 0.000045;
    final lats = pixels.map((p) => p.latitude).toSet().toList()..sort();
    final lons = pixels.map((p) => p.longitude).toSet().toList()..sort();
    var minDLat = 1.0;
    var minDLon = 1.0;
    for (var i = 1; i < lats.length; i++) {
      final d = (lats[i] - lats[i - 1]).abs();
      if (d > 1e-9 && d < minDLat) minDLat = d;
    }
    for (var i = 1; i < lons.length; i++) {
      final d = (lons[i] - lons[i - 1]).abs();
      if (d > 1e-9 && d < minDLon) minDLon = d;
    }
    final step = minDLat < 1.0 && minDLon < 1.0
        ? (minDLat < minDLon ? minDLat : minDLon)
        : 0.00009;
    return step * 0.48;
  }

  double? get meanNdmi {
    if (pixels.isEmpty) return null;
    var sum = 0.0;
    for (final p in pixels) {
      sum += p.ndmi;
    }
    return sum / pixels.length;
  }
}

class PlotLayerResponse {
  final String? tileUrl;
  final Map<String, dynamic>? pixelSummary;
  /// properties from features[0] — plot_name, area_acres, tile_url, dates, etc.
  final Map<String, dynamic>? featureProperties;
  final Map<String, dynamic> raw;
  /// AOI from features[0].geometry — fit map like Leaflet `fitBounds`.
  final LatLngBounds? aoiBounds;
  /// Exact lat/lng of the highest-risk pixel cluster from GeoJSON features
  /// — same point the heatmap tile shows as the hotspot
  final double? hotspotLat;
  final double? hotspotLng;

  PlotLayerResponse({
    required this.tileUrl,
    required this.pixelSummary,
    required this.featureProperties,
    required this.raw,
    this.aoiBounds,
    this.hotspotLat,
    this.hotspotLng,
  });

  /// Normalized GEE template for flutter_map / Leaflet `{z}/{x}/{y}`.
  String? get normalizedTileUrl =>
      tileUrl == null ? null : PlotLayerApi.normalizeGeeTileUrl(tileUrl!);

  double? _pct(String key) =>
      (pixelSummary?[key] as num?)?.toDouble();

  double? get healthyPixelPct => _pct('healthy_pixel_percentage');
  double? get moderatePixelPct => _pct('moderate_pixel_percentage');
  double? get weakPixelPct => _pct('weak_pixel_percentage');
  double? get stressPixelPct => _pct('stress_pixel_percentage');
  int? get totalPixelCount =>
      (pixelSummary?['total_pixel_count'] as num?)?.toInt();

  String? get dataSource =>
      featureProperties?['data_source'] as String? ??
      featureProperties?['sensor'] as String? ??
      featureProperties?['sensor_used'] as String? ??
      pixelSummary?['sensor_used'] as String?;
  double? get areaAcres =>
      (featureProperties?['area_acres'] as num?)?.toDouble();
  String? get analysisStartDate =>
      featureProperties?['start_date'] as String? ??
      pixelSummary?['analysis_start_date'] as String? ??
      pixelSummary?['start_date'] as String?;
  String? get analysisEndDate =>
      featureProperties?['end_date'] as String? ??
      pixelSummary?['analysis_end_date'] as String? ??
      pixelSummary?['end_date'] as String?;
  String? get latestImageDate =>
      featureProperties?['latest_image_date'] as String? ??
      featureProperties?['letest_image_date'] as String? ??
      pixelSummary?['latest_image_date'] as String?;
  int? get imageCount =>
      (featureProperties?['image_count'] as num?)?.toInt() ??
      (featureProperties?['image_count_in_range'] as num?)?.toInt();

  /// Water uptake — API uses `adequat_*` (typo) and `very_healthy_*`.
  double? get waterOkPct {
    final adq = _pct('adequat_pixel_percentage') ??
        _pct('adequate_pixel_percentage') ??
        0;
    final exc = _pct('excellent_pixel_percentage') ?? 0;
    final vh  = _pct('very_healthy_pixel_percentage') ?? 0;
    final sum = adq + exc + vh;
    return sum > 0 ? sum : null;
  }

  double? get waterDeficientPct => _pct('deficient_pixel_percentage');

  /// Soil moisture map layer — dominant category from pixel_summary.
  String? get soilStatLine {
    final excellent = _pct('excellent_pixel_percentage') ?? 0;
    final adequate  = _pct('adequate_pixel_percentage') ?? 0;
    final excess    = _pct('excess_pixel_percentage') ?? 0;
    final less      = _pct('less_pixel_percentage') ?? 0;
    final shallow   = _pct('shallow_water_pixel_percentage') ?? 0;
    if (excellent + adequate > 0) {
      return '${(excellent + adequate).toStringAsFixed(0)}% moist';
    }
    if (less > 0) return '${less.toStringAsFixed(0)}% dry';
    if (excess > 0) return '${excess.toStringAsFixed(0)}% excess';
    if (shallow > 0) return '${shallow.toStringAsFixed(0)}% shallow';
    return null;
  }

  /// Pest — sum of all affected categories.
  double? get pestRiskPct {
    final chewing = _pct('chewing_affected_pixel_percentage') ?? 0;
    final fungi   = _pct('fungi_affected_pixel_percentage') ?? 0;
    final sucking = _pct('sucking_affected_pixel_percentage') ?? 0;
    final wilt    = _pct('wilt_affected_pixel_percentage') ?? 0;
    final soilB   = _pct('SoilBorn_affected_pixel_percentage') ?? 0;
    final total   = chewing + fungi + sucking + wilt + soilB;
    return total > 0 ? total : null;
  }

  int? _count(String key) => (pixelSummary?[key] as num?)?.toInt();

  /// Parses a `<category>_pixel_coordinates` array — each element is
  /// `[lng, lat]` (GeoJSON order) — into a `List<LatLng>` ready to plot.
  /// Returns null if the key is missing entirely (as opposed to present
  /// but empty), so callers can tell "this category has no location
  /// data in the API response at all" (e.g. pest's `healthy` category,
  /// which only ever reports a count) apart from "zero pixels matched".
  List<LatLng>? _coords(String key) {
    final raw = pixelSummary?[key];
    if (raw is! List) return null;
    final out = <LatLng>[];
    for (final entry in raw) {
      if (entry is List && entry.length >= 2) {
        final lng = (entry[0] as num?)?.toDouble();
        final lat = (entry[1] as num?)?.toDouble();
        if (lng != null && lat != null) out.add(LatLng(lat, lng));
      }
    }
    return out;
  }

  /// Pest layer — per-category pixel COUNTS (not just %), straight from
  /// pixel_summary. Healthy uses `healthy_pixel_count`; the rest use the
  /// exact `<category>_pixel_count` keys the API returns (note SoilBorn's
  /// count key has no `_affected` in it, unlike its own percentage key —
  /// that's the API's own naming, not a typo introduced here).
  int? get healthyPixelCount        => _count('healthy_pixel_count');
  int? get chewingAffectedCount     => _count('chewing_affected_pixel_count');
  int? get fungiAffectedCount       => _count('fungi_affected_pixel_count');
  int? get suckingAffectedCount     => _count('sucking_affected_pixel_count');
  int? get wiltAffectedCount        => _count('wilt_affected_pixel_count');
  int? get soilBornAffectedCount    => _count('SoilBorn_pixel_count');

  /// Pest layer — per-category pixel COORDINATES, for plotting exactly
  /// which spots in the field matched each category. Note there is no
  /// coordinate list for `healthy` — the API only ever reports a count
  /// for that one category, never its pixel locations.
  List<LatLng>? get chewingAffectedCoords  => _coords('chewing_affected_pixel_coordinates');
  List<LatLng>? get fungiAffectedCoords    => _coords('fungi_affected_pixel_coordinates');
  List<LatLng>? get suckingAffectedCoords  => _coords('sucking_affected_pixel_coordinates');
  List<LatLng>? get wiltAffectedCoords     => _coords('wilt_affected_pixel_coordinates');
  List<LatLng>? get soilBornAffectedCoords => _coords('SoilBorn_affected_pixel_coordinates');

  /// Water-uptake layer — per-category pixel COUNTS. API uses `adequat_*`
  /// (typo, not fixed here on purpose — matching the real field name).
  int? get waterDeficientCount   => _count('deficient_pixel_count');
  int? get waterLessCount        => _count('less_pixel_count');
  int? get waterAdequateCount    => _count('adequat_pixel_count');
  int? get waterExcellentCount   => _count('excellent_pixel_count');
  int? get waterVeryHealthyCount => _count('very_healthy_pixel_count');

  /// Water-uptake layer — per-category pixel COORDINATES. Unlike pest,
  /// every water category (including the "healthiest" one) does report
  /// its pixel locations.
  List<LatLng>? get waterDeficientCoords   => _coords('deficient_pixel_coordinates');
  List<LatLng>? get waterLessCoords        => _coords('less_pixel_coordinates');
  List<LatLng>? get waterAdequateCoords    => _coords('adequat_pixel_coordinates');
  List<LatLng>? get waterExcellentCoords   => _coords('excellent_pixel_coordinates');
  List<LatLng>? get waterVeryHealthyCoords => _coords('very_healthy_pixel_coordinates');

  double? get pestHealthyPct {
    final total = totalPixelCount;
    final healthy = (pixelSummary?['healthy_pixel_count'] as num?)?.toInt();
    if (total != null && total > 0 && healthy != null) {
      return healthy / total * 100.0;
    }
    final risk = pestRiskPct;
    if (risk != null) return (100.0 - risk).clamp(0.0, 100.0);
    return null;
  }

  /// Primary scalar for growth badge — healthy % when mean is absent.
  double? get growthScore {
    final mean = (pixelSummary?['mean'] as num?)?.toDouble()
        ?? (pixelSummary?['average'] as num?)?.toDouble();
    if (mean != null) return mean.clamp(0.0, 1.0);
    final healthy = healthyPixelPct;
    if (healthy != null) return (healthy / 100.0).clamp(0.0, 1.0);
    return null;
  }

  /// One-line stat for mini-map / layer badge per layer type.
  String statLineFor(String layerLabel) {
    switch (layerLabel.toUpperCase()) {
      case 'GROWTH':
        final healthy = healthyPixelPct;
        if (healthy != null) return '${healthy.toStringAsFixed(0)}% healthy';
        final score = growthScore;
        if (score != null) return '${(score * 100).toStringAsFixed(0)}% growth';
        break;
      case 'WATER':
        final ok = waterOkPct;
        if (ok != null) return '${ok.toStringAsFixed(0)}% uptake ok';
        final def = waterDeficientPct;
        if (def != null) return '${def.toStringAsFixed(0)}% deficient';
        break;
      case 'SOIL':
        final line = soilStatLine;
        if (line != null) return line;
        break;
      case 'PESTS':
        final risk = pestRiskPct;
        if (risk != null && risk > 0) {
          return '${risk.toStringAsFixed(1)}% pest risk';
        }
        final healthy = pestHealthyPct;
        if (healthy != null) return '${healthy.toStringAsFixed(0)}% healthy';
        break;
    }
    return '';
  }

  String metaLine() {
    final parts = <String>[];
    if (areaAcres != null) parts.add('${areaAcres!.toStringAsFixed(2)} ac');
    if (dataSource != null && dataSource!.isNotEmpty) parts.add(dataSource!);
    if (imageCount != null && imageCount! > 0) parts.add('$imageCount img');
    if (analysisStartDate != null && analysisEndDate != null) {
      parts.add('$analysisStartDate → $analysisEndDate');
    }
    return parts.join(' · ');
  }

  factory PlotLayerResponse.fromJson(Map<String, dynamic> json) {
    final ps = json['pixel_summary'];
    String? tile = PlotLayerApi.tileUrlFromGeoJson(json);
    final aoiBounds = PlotLayerApi.boundsFromGeoJson(json);
    double? hotLat, hotLng;
    Map<String, dynamic>? featureProps;

    final feats = json['features'];
    if (feats is List && feats.isNotEmpty) {
      // Find the feature with the highest risk score in properties
      Map<String, dynamic>? bestFeature;
      double bestScore = -1;

      final f0 = feats.first;
      if (f0 is Map<String, dynamic>) {
        final props0 = f0['properties'];
        if (props0 is Map<String, dynamic>) featureProps = props0;
      }

      for (final f in feats) {
        if (f is! Map<String, dynamic>) continue;
        final props = f['properties'];

        if (featureProps == null && props is Map<String, dynamic>) {
          featureProps = props;
        }

        // Find highest risk score — APIs use different field names
        if (props is Map<String, dynamic>) {
          final score = (props['risk_score'] as num?)?.toDouble()
              ?? (props['high_risk_pct'] as num?)?.toDouble()
              ?? (props['pest_score'] as num?)?.toDouble()
              ?? (props['score'] as num?)?.toDouble()
              ?? (props['value'] as num?)?.toDouble()
              ?? 0.0;
          if (score > bestScore) {
            bestScore = score;
            bestFeature = f;
          }
        }
      }

      // Use first feature as fallback if no scores found
      bestFeature ??= feats.first is Map<String, dynamic>
          ? feats.first as Map<String, dynamic>
          : null;

      // Extract centroid from geometry of best feature
      if (bestFeature != null) {
        final geom = bestFeature['geometry'];
        if (geom is Map<String, dynamic>) {
          final type   = geom['type'] as String?;
          final coords = geom['coordinates'];

          if (type == 'Point' && coords is List && coords.length >= 2) {
            // Point: [lng, lat]
            hotLng = (coords[0] as num?)?.toDouble();
            hotLat = (coords[1] as num?)?.toDouble();

          } else if (type == 'Polygon' && coords is List && coords.isNotEmpty) {
            // Polygon: [[[lng,lat],...]] — compute centroid of outer ring
            final ring = coords[0] as List?;
            if (ring != null && ring.isNotEmpty) {
              double sumLat = 0, sumLng = 0;
              int count = 0;
              for (final pt in ring) {
                if (pt is List && pt.length >= 2) {
                  sumLng += (pt[0] as num).toDouble();
                  sumLat += (pt[1] as num).toDouble();
                  count++;
                }
              }
              if (count > 0) {
                hotLat = sumLat / count;
                hotLng = sumLng / count;
              }
            }

          } else if (type == 'MultiPolygon' && coords is List && coords.isNotEmpty) {
            // MultiPolygon — use centroid of first polygon
            final poly = coords[0];
            if (poly is List && poly.isNotEmpty) {
              final ring = poly[0] as List?;
              if (ring != null && ring.isNotEmpty) {
                double sumLat = 0, sumLng = 0;
                int count = 0;
                for (final pt in ring) {
                  if (pt is List && pt.length >= 2) {
                    sumLng += (pt[0] as num).toDouble();
                    sumLat += (pt[1] as num).toDouble();
                    count++;
                  }
                }
                if (count > 0) {
                  hotLat = sumLat / count;
                  hotLng = sumLng / count;
                }
              }
            }
          }
        }
      }
    }

    return PlotLayerResponse(
      tileUrl:           tile,
      pixelSummary:      ps is Map<String, dynamic> ? ps : null,
      featureProperties: featureProps,
      raw:               json,
      aoiBounds:         aoiBounds,
      hotspotLat:        hotLat,
      hotspotLng:        hotLng,
    );
  }
}