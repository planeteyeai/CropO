import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import '../config/app_env.dart';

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

  /// Fetches soil moisture stack for [plotName].
  /// Endpoint (preferred): GET {baseUrl}/irrigation-and-soil-moisture?plot_name={plotName}
  /// Fallback:             GET {baseUrl}/soil-moisture/{plotName}
  static Future<SoilMoistureResult> fetch(String plotName) async {
    final preferred = Uri.parse('$baseUrl/irrigation-and-soil-moisture')
        .replace(queryParameters: {'plot_name': plotName});

    http.Response r;
    try {
      r = await http
          .get(preferred, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 30));
    } catch (e) {
      return _fetchLegacy(plotName);
    }

    if (r.statusCode == 404 || r.statusCode == 405) {
      return _fetchLegacy(plotName);
    }

    if (r.statusCode != 200) {
      throw SoilMoistureApiException(
          'HTTP ${r.statusCode}: ${r.body.length > 200 ? r.body.substring(0, 200) : r.body}');
    }
    final decoded = jsonDecode(r.body);
    if (decoded is! Map<String, dynamic>) {
      throw const SoilMoistureApiException('Invalid JSON — expected object');
    }

    final preferredResult = SoilMoistureResult.fromJson(decoded);
    if (preferredResult.latitude == 0.0 && preferredResult.longitude == 0.0) {
      try {
        final legacy = await _fetchLegacy(plotName);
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
      } catch (_) {}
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
          'HTTP ${r.statusCode}: ${r.body.length > 200 ? r.body.substring(0, 200) : r.body}');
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

  factory SoilMoistureDay.fromJson(Map<String, dynamic> j) => SoilMoistureDay(
    day: (j['day'] as String?) ?? (j['date'] as String?) ?? '',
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
    final ts = j['time_series'];
    if (ts is List) {
      stack = ts
          .whereType<Map<String, dynamic>>()
          .map(SoilMoistureDay.fromJson)
          .toList();
    } else {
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

  static Future<PlotLayerResponse> fetchGrowth(String plotName) =>
      _fetch('/analyze_Growth', {'plot_name': plotName});

  static Future<PlotLayerResponse> fetchWater(String plotName) =>
      _fetch('/wateruptake', {'plot_name': plotName});

  static Future<PlotLayerResponse> fetchSoil(
          String plotName, String endDate) =>
      _fetch('/SoilMoisture', {'plot_name': plotName, 'end_date': endDate});

  static Future<PlotLayerResponse> fetchPest(
          String plotName, String endDate) =>
      _fetch('/pest-detection', {'plot_name': plotName, 'end_date': endDate});

  static const _acceptJson = {'Accept': 'application/json'};
  static const _jsonHeaders = {
    'Accept':       'application/json',
    'Content-Type': 'application/json',
  };

  /// FastAPI declares plot_name as a Query param → must be in the URL.
  /// The server rejects GET (405) but accepts POST with query params in URL.
  static Future<PlotLayerResponse> _fetch(
    String path,
    Map<String, String> fields,
  ) async {
    // Keep params in URL as query string — FastAPI reads them from "query"
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: fields);

    final r = await http
        .post(uri, headers: _acceptJson)
        .timeout(const Duration(seconds: 45));

    if (r.statusCode != 200) {
      throw PlotLayerApiException(
          'HTTP ${r.statusCode}: ${r.body.length > 200 ? r.body.substring(0, 200) : r.body}');
    }
    final decoded = jsonDecode(r.body);
    if (decoded is! Map<String, dynamic>) {
      throw const PlotLayerApiException('Invalid JSON (expected object)');
    }
    return PlotLayerResponse.fromJson(decoded);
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
//  PIXEL STATUS API  — GET /pixel-status
//  Returns pixel-wise analysis for a specific lat/lng point.
//  API docs: https://cropoappapis.up.railway.app/docs
//  Parameters: lat (required), lon (required), end_date (optional), as_of (optional)
// ═══════════════════════════════════════════════════════════════════════════

class PixelStatusApi {
  static String get baseUrl => AppEnv.plotLayerBaseUrl;

  /// Fetch pixel-wise status for a specific coordinate.
  /// [lat] and [lon] are required. [endDate] is optional (yyyy-MM-dd).
  static Future<PixelStatusResult> fetch({
    required double lat,
    required double lon,
    String? endDate,
  }) async {
    final params = <String, String>{
      'lat': lat.toStringAsFixed(7),
      'lon': lon.toStringAsFixed(7),
    };
    if (endDate != null && endDate.isNotEmpty) params['end_date'] = endDate;

    final uri = Uri.parse('$baseUrl/pixel-status').replace(queryParameters: params);
    try {
      final r = await http
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) {
        throw PixelStatusApiException('HTTP ${r.statusCode}');
      }
      final decoded = jsonDecode(r.body);
      if (decoded is! Map<String, dynamic>) {
        throw const PixelStatusApiException('Invalid JSON');
      }
      return PixelStatusResult.fromJson(decoded);
    } catch (e) {
      if (e is PixelStatusApiException) rethrow;
      throw PixelStatusApiException('Network error: $e');
    }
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
  final String? pixelDate;         // date of the image used
  final String? status;            // e.g. "healthy" / "stressed"
  final Map<String, dynamic> raw;

  const PixelStatusResult({
    this.soilMoisture,
    this.ndvi,
    this.waterUptake,
    this.pestRisk,
    this.growthIndex,
    this.pixelDate,
    this.status,
    required this.raw,
  });

  factory PixelStatusResult.fromJson(Map<String, dynamic> j) {
    // API may nest under 'data', 'result', or top level — handle all
    final d = (j['data'] ?? j['result'] ?? j) as Map<String, dynamic>;

    double? _num(String key) => (d[key] as num?)?.toDouble();

    // Pest risk may be 0–100 or 0–1 — normalise to 0–1
    double? pest = _num('pest_risk') ?? _num('pest_score') ?? _num('pests');
    if (pest != null && pest > 1.0) pest = pest / 100.0;

    double? moisture = _num('soil_moisture') ?? _num('moisture') ?? _num('water_content');
    if (moisture != null && moisture <= 1.0) moisture = moisture * 100.0;

    double? water = _num('water_uptake') ?? _num('water') ?? _num('water_index');
    if (water != null && water <= 1.0) water = water * 100.0;

    return PixelStatusResult(
      soilMoisture: moisture,
      ndvi:         _num('ndvi') ?? _num('growth_index'),
      waterUptake:  water,
      pestRisk:     pest,
      growthIndex:  _num('growth') ?? _num('canopy'),
      pixelDate:    d['pixel_date'] as String? ?? d['date'] as String?,
      status:       d['status'] as String? ?? d['health'] as String?,
      raw:          j,
    );
  }

  /// Human-readable water uptake label
  String get waterLabel {
    if (waterUptake == null) return '--';
    final v = waterUptake!;
    if (v >= 70) return '${v.toStringAsFixed(1)}%  💧 High';
    if (v >= 35) return '${v.toStringAsFixed(1)}%  🟢 ok';
    return '${v.toStringAsFixed(1)}%  🟡 Low';
  }

  /// Human-readable moisture label
  String get moistureLabel {
    if (soilMoisture == null) return '--';
    final v = soilMoisture!;
    if (v >= 80) return '${v.toStringAsFixed(1)}%  🔵 High';
    if (v >= 40) return '${v.toStringAsFixed(1)}%  🟢 Good';
    return '${v.toStringAsFixed(1)}%  🟡 Low';
  }

  /// Human-readable pest label
  String get pestLabel {
    if (pestRisk == null) return '--';
    final v = pestRisk!;
    if (v > 0.7) return '${(v * 100).toStringAsFixed(0)}%  🔴 HIGH';
    if (v > 0.4) return '${(v * 100).toStringAsFixed(0)}%  🟡 MOD';
    return '${(v * 100).toStringAsFixed(0)}%  🟢 LOW';
  }

  /// Human-readable NDVI/growth label
  String get growthLabel {
    if (ndvi == null) return '--';
    final v = ndvi!;
    if (v > 0.6) return '${v.toStringAsFixed(2)}  🌿 Healthy';
    if (v > 0.3) return '${v.toStringAsFixed(2)}  🌱 Moderate';
    return '${v.toStringAsFixed(2)}  🍂 Stressed';
  }
}

class PlotLayerResponse {
  final String? tileUrl;
  final Map<String, dynamic>? pixelSummary;
  final Map<String, dynamic> raw;
  /// Exact lat/lng of the highest-risk pixel cluster from GeoJSON features
  /// — same point the heatmap tile shows as the hotspot
  final double? hotspotLat;
  final double? hotspotLng;

  PlotLayerResponse({
    required this.tileUrl,
    required this.pixelSummary,
    required this.raw,
    this.hotspotLat,
    this.hotspotLng,
  });

  factory PlotLayerResponse.fromJson(Map<String, dynamic> json) {
    final ps = json['pixel_summary'];
    String? tile;
    double? hotLat, hotLng;

    final feats = json['features'];
    if (feats is List && feats.isNotEmpty) {
      // Find the feature with the highest risk score in properties
      Map<String, dynamic>? bestFeature;
      double bestScore = -1;

      for (final f in feats) {
        if (f is! Map<String, dynamic>) continue;
        final props = f['properties'];

        // Extract tile_url from first feature
        if (tile == null && props is Map<String, dynamic>) {
          final u = props['tile_url'];
          if (u is String && u.isNotEmpty) tile = u;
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
      tileUrl:     tile,
      pixelSummary: ps is Map<String, dynamic> ? ps : null,
      raw:          json,
      hotspotLat:   hotLat,
      hotspotLng:   hotLng,
    );
  }
}
