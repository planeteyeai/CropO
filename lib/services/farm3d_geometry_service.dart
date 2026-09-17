import 'dart:math';
import '../widgets/crop_field_overlay.dart' show classifyCropFamily, CropFamily;

// ═══════════════════════════════════════════════════════════════════════════
//  FARM 3D GEOMETRY SERVICE
//
//  Local meter-space projection (same equirectangular approximation used
//  by crop_field_overlay's _buildGrid — fine at field scale) plus a
//  bearing-aligned crop grid generator, reworked to emit LOCAL METER
//  coordinates (x, z) instead of lat/lng, since the three.js scene works
//  in its own metric space rather than on a map.
//
//  x = east(+)/west(-) metres from field center
//  z = south(+)/north(-) metres from field center  (three.js convention:
//      camera looks down -Z by default, so "forward into the field" reads
//      naturally as +Z)
// ═══════════════════════════════════════════════════════════════════════════

class LocalPoint {
  final double x, z;
  const LocalPoint(this.x, this.z);
}

class CropPlacement {
  final double x, z;
  final int rowIndex, colIndex;
  final double rot, scale;
  const CropPlacement({
    required this.x, required this.z,
    required this.rowIndex, required this.colIndex,
    required this.rot, required this.scale,
  });
}

class Farm3DGeometryService {
  final double centerLat, centerLng;
  late final double _cosLat;

  Farm3DGeometryService({required this.centerLat, required this.centerLng}) {
    _cosLat = cos(centerLat * pi / 180);
  }

  /// Project a lat/lng to local metres from the field center.
  LocalPoint project(double lat, double lng) {
    final x = (lng - centerLng) * 111320.0 * _cosLat;
    final z = (lat - centerLat) * 111320.0 * -1; // north is -Z
    return LocalPoint(x, z);
  }

  /// Project a whole polygon ([[lat,lng],...]) to local metre points.
  List<LocalPoint> projectPolygon(List<List<double>> polygon) =>
      polygon.map((p) => project(p[0], p[1])).toList();

  /// Inverse of [project] — local metres back to lat/lng. Used when the
  /// UI needs to draw an already-projected point (e.g. an auto-generated
  /// crop grid point) back onto the lat/lng-indexed satellite preview.
  ({double lat, double lng}) unproject(double x, double z) {
    final lat = centerLat + (-z) / 111320.0;
    final lng = centerLng + x / (111320.0 * _cosLat);
    return (lat: lat, lng: lng);
  }

  /// Bearing of the field's longest edge, in the same local metre frame —
  /// used so crop rows run parallel to the field's own shape rather than
  /// true east-west, matching the 2D field animation's alignment logic.
  double longestEdgeBearingRad(List<LocalPoint> poly) {
    var bestLenSq = -1.0;
    var bestBearing = 0.0;
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i];
      final b = poly[(i + 1) % poly.length];
      final dx = b.x - a.x;
      final dz = b.z - a.z;
      final lenSq = dx * dx + dz * dz;
      if (lenSq > bestLenSq) {
        bestLenSq = lenSq;
        bestBearing = atan2(dz, dx);
      }
    }
    return bestBearing;
  }

  bool _inPoly(LocalPoint p, List<LocalPoint> poly) {
    var inside = false;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final a = poly[i], b = poly[j];
      final intersects = ((a.z > p.z) != (b.z > p.z)) &&
          (p.x < (b.x - a.x) * (p.z - a.z) / (b.z - a.z) + a.x);
      if (intersects) inside = !inside;
    }
    return inside;
  }

  /// Generate a bearing-aligned crop grid inside [localPoly], with real
  /// row/col indices (needed for stable per-plant variation seeding).
  /// Mirrors crop_field_overlay's _buildGrid density-safety behaviour —
  /// spacing inflates automatically for very large fields / tiny spacing
  /// so the 3D scene never has to instantiate an unreasonable plant count.
  List<CropPlacement> buildGrid(
    List<LocalPoint> localPoly, {
    required double rowSpacingM,
    required double plantSpacingM,
    int maxPoints = 4000,
  }) {
    if (localPoly.length < 3) return [];

    final theta = longestEdgeBearingRad(localPoly);
    final cosT = cos(theta), sinT = sin(theta);

    LocalPoint toAligned(LocalPoint p) => LocalPoint(
        p.x * cosT + p.z * sinT, -p.x * sinT + p.z * cosT);
    LocalPoint fromAligned(double ax, double az) => LocalPoint(
        ax * cosT - az * sinT, ax * sinT + az * cosT);

    final aligned = localPoly.map(toAligned).toList();
    var minAX = double.infinity, maxAX = -double.infinity;
    var minAZ = double.infinity, maxAZ = -double.infinity;
    for (final p in aligned) {
      if (p.x < minAX) minAX = p.x;
      if (p.x > maxAX) maxAX = p.x;
      if (p.z < minAZ) minAZ = p.z;
      if (p.z > maxAZ) maxAZ = p.z;
    }

    var rowStep = rowSpacingM.clamp(0.1, 50.0);
    var colStep = plantSpacingM.clamp(0.1, 50.0);
    for (var iter = 0; iter < 40; iter++) {
      final est = ((maxAZ - minAZ) / rowStep).ceil() * ((maxAX - minAX) / colStep).ceil();
      if (est <= maxPoints * 0.85) break;
      rowStep *= 1.15;
      colStep *= 1.15;
    }

    final out = <CropPlacement>[];
    var row = 0;
    for (var az = minAZ - rowStep; az <= maxAZ + rowStep; az += rowStep) {
      var col = 0;
      for (var ax = minAX - colStep; ax <= maxAX + colStep; ax += colStep) {
        final p = fromAligned(ax, az);
        if (_inPoly(p, localPoly)) {
          final seed = Object.hash(row, col);
          final rng = Random(seed);
          out.add(CropPlacement(
            x: p.x, z: p.z,
            rowIndex: row, colIndex: col,
            rot: (rng.nextDouble() - 0.5) * 8 * pi / 180,
            scale: 0.85 + rng.nextDouble() * 0.30,
          ));
        }
        col++;
      }
      row++;
      if (out.length > maxPoints * 2) break;
    }
    return out;
  }

  /// Map the app's existing ~30-way CropFamily classification down to a
  /// small set of 3D archetypes — the three.js scene draws one procedural
  /// mesh style per archetype rather than a unique model per crop family,
  /// which keeps the scene light enough to run smoothly on typical
  /// farmer devices while still looking visually distinct per crop type.
  static String archetypeFor(String cropType, [String? fieldName]) {
    final family = classifyCropFamily(cropType, fieldName);
    switch (family) {
      case CropFamily.wheat:
      case CropFamily.wheatBitmap:
      case CropFamily.rice:
      case CropFamily.sesame:
        return 'stalk';
      case CropFamily.corn:
        return 'corn';
      case CropFamily.sugarcane:
      case CropFamily.sugarcaneBitmap:
      case CropFamily.bambooBitmap:
        return 'cane';
      case CropFamily.cotton:
      case CropFamily.cottonBitmap:
        return 'cottonBush';
      case CropFamily.sunflower:
      case CropFamily.marigold:
        return 'flowerHead';
      case CropFamily.legume:
      case CropFamily.veggie:
      case CropFamily.brinjal:
      case CropFamily.pepper:
      case CropFamily.tomato:
      case CropFamily.okra:
      case CropFamily.herb:
      case CropFamily.mustard:
      case CropFamily.teaBitmap:
        return 'bush';
      case CropFamily.tuber:
        return 'lowFoliage';
      case CropFamily.tree:
      case CropFamily.mango:
      case CropFamily.pomegranate:
      case CropFamily.lychee:
      case CropFamily.kiwi:
      case CropFamily.sweetlime:
      case CropFamily.apple:
      case CropFamily.banana:
      case CropFamily.coconut:
        return 'orchardTree';
      case CropFamily.grape:
        return 'vine';
      case CropFamily.watermelon:
        return 'groundVine';
      case CropFamily.strawberry:
        return 'lowFoliage';
      case CropFamily.cabbage:
      case CropFamily.cabbageBitmap:
      case CropFamily.cauliflowerBitmap:
        return 'head';
      case CropFamily.grass:
      case CropFamily.none:
        return 'stalk';
    }
  }
}
