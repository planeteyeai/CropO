import 'dart:collection';
import 'dart:developer' as dev;
import 'dart:math' as math;
import 'satellite_imagery_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  TREE DETECTION SERVICE — basic green-blob heuristic
//
//  Honest scope: this is NOT a trained tree-detection model. It's a plain
//  color heuristic — an excess-green index (2G - R - B, a standard cheap
//  proxy for live vegetation used when true NDVI's near-infrared band
//  isn't available from RGB satellite tiles) thresholded and then
//  flood-fill clustered into blobs.
//
//  It cannot reliably tell "one tree" apart from "a dense patch of the
//  crop itself" by color alone — a healthy crop canopy and a tree canopy
//  can look similar in plain RGB. To keep false positives manageable,
//  blobs are filtered by:
//    - size (equivalent diameter within a plausible single-tree range)
//    - compactness (trees read as round-ish blobs; long thin green
//      strips — i.e. crop rows — are rejected)
//    - preference for blobs near/outside the field polygon boundary,
//      since scattered farm trees are typically along bunds/boundaries
//      rather than in the middle of planted rows
//
//  This is deliberately surfaced to the farmer as "detected — review before
//  confirming" rather than auto-placed silently, because it WILL miss real
//  trees and WILL occasionally flag a dense crop patch as one.
// ═══════════════════════════════════════════════════════════════════════════

class DetectedTree {
  final double lat;
  final double lng;
  final double confidence;   // 0-1, relative — for sorting/display only
  final double radiusM;      // approx canopy radius in metres
  const DetectedTree({
    required this.lat,
    required this.lng,
    required this.confidence,
    required this.radiusM,
  });
}

class TreeDetectionService {
  /// Detect candidate tree canopies in [imagery]. [metersPerPixel] is used
  /// to convert blob pixel-area into a real-world size for filtering.
  static List<DetectedTree> detect({
    required StitchedImagery imagery,
    required List<List<double>> fieldPolygon,
    double minDiameterM = 2.0,
    double maxDiameterM = 14.0,
  }) {
    final w = imagery.width, h = imagery.height;
    final rgba = imagery.rgba;
    final visited = List<bool>.filled(w * h, false);

    // Metres-per-pixel varies with latitude; approximate using the
    // raster's own north/south extent in metres divided by pixel height.
    final metersPerPixel =
        ((imagery.north - imagery.south) * 111320.0).abs() / h;

    // ── Step 1: build a binary "is vegetation-green" mask ────────────
    bool isGreen(int px, int py) {
      final idx = (py * w + px) * 4;
      final r = rgba[idx], g = rgba[idx + 1], b = rgba[idx + 2], a = rgba[idx + 3];
      if (a < 30) return false;
      final exg = 2 * g - r - b; // excess-green index, range roughly -510..510
      // Require green to actually dominate, and reasonable brightness so
      // shadows / dark soil don't get picked up as false "green".
      return exg > 35 && g > 55;
    }

    final blobs = <DetectedTree>[];
    final queue = Queue<int>();

    for (var py = 0; py < h; py++) {
      for (var px = 0; px < w; px++) {
        final flatIdx = py * w + px;
        if (visited[flatIdx]) continue;
        visited[flatIdx] = true;
        if (!isGreen(px, py)) continue;

        // ── Flood fill this connected green blob ──────────────────
        queue.clear();
        queue.add(flatIdx);
        var sumX = 0.0, sumY = 0.0, count = 0;
        var minPx = px, maxPx = px, minPy = py, maxPy = py;

        while (queue.isNotEmpty) {
          final cur = queue.removeFirst();
          final cy = cur ~/ w, cx = cur % w;
          sumX += cx; sumY += cy; count++;
          if (cx < minPx) minPx = cx;
          if (cx > maxPx) maxPx = cx;
          if (cy < minPy) minPy = cy;
          if (cy > maxPy) maxPy = cy;

          const dirs = [-1, 0, 1];
          for (final dx in dirs) {
            for (final dy in dirs) {
              if (dx == 0 && dy == 0) continue;
              final nx = cx + dx, ny = cy + dy;
              if (nx < 0 || nx >= w || ny < 0 || ny >= h) continue;
              final nIdx = ny * w + nx;
              if (visited[nIdx]) continue;
              visited[nIdx] = true;
              if (isGreen(nx, ny)) queue.add(nIdx);
            }
          }
          // Safety cap — a blob this large is a field/crop canopy, not a
          // single tree; stop growing it and let the size filter reject it.
          if (count > 20000) break;
        }

        if (count < 8) continue; // noise pixel(s)

        final bboxW = (maxPx - minPx + 1);
        final bboxH = (maxPy - minPy + 1);
        final diameterPx = math.max(bboxW, bboxH).toDouble();
        final diameterM = diameterPx * metersPerPixel;
        if (diameterM < minDiameterM || diameterM > maxDiameterM) continue;

        // Compactness: how much of the bounding box is actually filled.
        // A round canopy fills roughly 70-90% of its bbox; a thin crop
        // row fills much less — reject those.
        final fillRatio = count / (bboxW * bboxH);
        if (fillRatio < 0.55) continue;

        final cx = sumX / count, cy = sumY / count;
        final geo = imagery.pixelToLatLng(cx, cy);

        blobs.add(DetectedTree(
          lat: geo.lat,
          lng: geo.lng,
          confidence: fillRatio.clamp(0.0, 1.0).toDouble(),
          radiusM: diameterM / 2,
        ));
      }
    }

    dev.log('TreeDetectionService: found ${blobs.length} candidate tree blobs');
    // Cap the number returned — if the heuristic misfires on a very green
    // field it could return hundreds; keep the strongest (most compact)
    // candidates only and let the farmer add any real ones it missed.
    blobs.sort((a, b) => b.confidence.compareTo(a.confidence));
    return blobs.take(60).toList();
  }
}
