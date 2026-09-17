import 'dart:async';
import 'dart:developer' as dev;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:http/http.dart' as http;

// ═══════════════════════════════════════════════════════════════════════════
//  SATELLITE IMAGERY SERVICE
//
//  Fetches the Google satellite tiles (same source already used by the
//  main map screen — mt1.google.com/vt/lyrs=s, no API key needed) covering
//  a field's polygon, and stitches them into one composite raster.
//
//  Used for two things:
//    1. The ground-plane texture in the 3D farm layout scene.
//    2. Pixel input for TreeDetectionService's green-blob heuristic.
//
//  Zoom 19 is used (not the z=14 used elsewhere for coarse heatmap
//  scanning) — farm plots are small (often well under a hectare) and
//  need close-up resolution for tree canopies to be visually distinguishable
//  at all. At z=19 each tile covers roughly 150m x 150m at mid-latitudes.
// ═══════════════════════════════════════════════════════════════════════════

class StitchedImagery {
  final Uint8List rgba;     // raw RGBA pixels, row-major, width*height*4
  final Uint8List pngBytes; // encoded PNG, for direct display / texture upload
  final int width;
  final int height;
  final double north, south, east, west; // geographic bounds of the raster

  const StitchedImagery({
    required this.rgba,
    required this.pngBytes,
    required this.width,
    required this.height,
    required this.north,
    required this.south,
    required this.east,
    required this.west,
  });

  /// Convert a lat/lng inside these bounds to a pixel offset in the raster.
  ui.Offset latLngToPixel(double lat, double lng) {
    final fx = (lng - west) / (east - west);
    final fy = (north - lat) / (north - south);
    return ui.Offset(fx * width, fy * height);
  }

  /// Convert a pixel offset back to lat/lng.
  ({double lat, double lng}) pixelToLatLng(double px, double py) {
    final lng = west + (px / width) * (east - west);
    final lat = north - (py / height) * (north - south);
    return (lat: lat, lng: lng);
  }
}

class SatelliteImageryService {
  static const int _tileSize = 256;

  /// Fetch + stitch satellite tiles covering [polygon] (list of [lat,lng]),
  /// padded by [paddingFrac] of the bounding box on each side so trees and
  /// wells just outside the plot boundary are still visible/detectable.
  static Future<StitchedImagery?> fetchForPolygon({
    required List<List<double>> polygon,
    int zoom = 19,
    double paddingFrac = 0.25,
    String tileUrlTemplate = 'https://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}',
  }) async {
    if (polygon.isEmpty) return null;

    try {
      final lats = polygon.map((p) => p[0]).toList();
      final lngs = polygon.map((p) => p[1]).toList();
      var minLat = lats.reduce(math.min);
      var maxLat = lats.reduce(math.max);
      var minLng = lngs.reduce(math.min);
      var maxLng = lngs.reduce(math.max);

      final padLat = (maxLat - minLat).clamp(0.0002, 10.0) * paddingFrac;
      final padLng = (maxLng - minLng).clamp(0.0002, 10.0) * paddingFrac;
      minLat -= padLat; maxLat += padLat;
      minLng -= padLng; maxLng += padLng;

      final tl = _latLngToTile(maxLat, minLng, zoom); // top-left
      final br = _latLngToTile(minLat, maxLng, zoom); // bottom-right

      // Cap the stitch grid so we never fetch/decode an unreasonable
      // number of tiles (e.g. huge/malformed polygon) or blow memory
      // compositing them. (num.clamp returns num even on an int receiver,
      // so it's cast back to int explicitly here.)
      final int xCount = (br.x - tl.x + 1).clamp(1, 6).toInt();
      final int yCount = (br.y - tl.y + 1).clamp(1, 6).toInt();

      final compositeW = xCount * _tileSize;
      final compositeH = yCount * _tileSize;

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);

      final futures = <Future<void>>[];
      for (var ix = 0; ix < xCount; ix++) {
        for (var iy = 0; iy < yCount; iy++) {
          final tx = tl.x + ix;
          final ty = tl.y + iy;
          final url = tileUrlTemplate
              .replaceAll('{z}', zoom.toString())
              .replaceAll('{x}', tx.toString())
              .replaceAll('{y}', ty.toString());
          futures.add(_fetchTile(url).then((img) {
            if (img != null) {
              canvas.drawImage(
                img,
                ui.Offset(ix * _tileSize.toDouble(), iy * _tileSize.toDouble()),
                ui.Paint(),
              );
            }
          }));
        }
      }
      await Future.wait(futures);

      final picture = recorder.endRecording();
      final composite = await picture.toImage(compositeW, compositeH);
      final byteData = await composite.toByteData(format: ui.ImageByteFormat.rawRgba);
      final pngData = await composite.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null || pngData == null) return null;

      // Geographic bounds of the composite raster — top-left tile's
      // northwest corner to bottom-right tile's southeast corner.
      final north = _tileToLat(tl.y, zoom);
      final west = _tileToLng(tl.x, zoom);
      final south = _tileToLat(tl.y + yCount, zoom);
      final east = _tileToLng(tl.x + xCount, zoom);

      return StitchedImagery(
        rgba: byteData.buffer.asUint8List(),
        pngBytes: pngData.buffer.asUint8List(),
        width: compositeW,
        height: compositeH,
        north: north, south: south, east: east, west: west,
      );
    } catch (e) {
      dev.log('SatelliteImageryService.fetchForPolygon error: $e');
      return null;
    }
  }

  static Future<ui.Image?> _fetchTile(String url) async {
    try {
      final resp = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;
      final codec = await ui.instantiateImageCodec(resp.bodyBytes);
      final frame = await codec.getNextFrame();
      return frame.image;
    } catch (e) {
      dev.log('SatelliteImageryService: tile fetch failed for $url: $e');
      return null;
    }
  }

  static _TileXY _latLngToTile(double lat, double lng, int z) {
    final n = 1 << z;
    final x = ((lng + 180.0) / 360.0 * n).floor();
    final latR = lat * math.pi / 180.0;
    final y = ((1.0 - math.log(math.tan(latR) + 1.0 / math.cos(latR)) / math.pi) / 2.0 * n).floor();
    return _TileXY(x.clamp(0, n - 1).toInt(), y.clamp(0, n - 1).toInt());
  }

  static double _tileToLat(int y, int z) {
    final n = 1 << z;
    final yFrac = y / n;
    final latR = math.atan(_sinh(math.pi * (1 - 2 * yFrac)));
    return latR * 180.0 / math.pi;
  }

  static double _tileToLng(int x, int z) {
    final n = 1 << z;
    return x / n * 360.0 - 180.0;
  }

  static double _sinh(double x) => (math.exp(x) - math.exp(-x)) / 2;
}

class _TileXY {
  final int x, y;
  const _TileXY(this.x, this.y);
}
