import 'dart:convert';
import '../utils/mixpanel_events.dart';
import 'package:flutter/material.dart';
import '../constants/app_constants.dart' show AppColors, FieldModel;
import '../services/satellite_imagery_service.dart';
import '../services/tree_detection_service.dart';
import '../services/gemini_satellite_scan_service.dart';
import '../services/farm3d_geometry_service.dart';
import '../widgets/tx.dart';
import 'farm_3d_view_screen.dart';
import '../utils/mixpanel_events.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  FARM 3D LAYOUT SCREEN
//
//  Flow: stitch satellite imagery for the field → scan it with Gemini
//  vision for candidate trees AND wells/ponds (falling back to the
//  offline green-blob heuristic for trees only if no Gemini key is
//  configured or the call fails — wells then stay manual-only) → farmer
//  reviews/edits every candidate before anything is placed → auto-
//  generated crop grid, with manual add/remove override → hand
//  everything off to the 3D WebView scene.
// ═══════════════════════════════════════════════════════════════════════════

enum _EditMode { trees, wells, crops }

class Farm3DLayoutScreen extends StatefulWidget {
  final FieldModel field;
  const Farm3DLayoutScreen({super.key, required this.field});

  @override
  State<Farm3DLayoutScreen> createState() => _Farm3DLayoutScreenState();
}

class _Farm3DLayoutScreenState extends State<Farm3DLayoutScreen> {
  bool _loading = true;
  String _loadingLabel = 'Fetching satellite imagery…';
  String? _error;

  StitchedImagery? _imagery;
  late Farm3DGeometryService _geo;

  final List<_GeoPoint> _trees = []; // includes both detected + manually added
  final List<_GeoPoint> _wells = [];
  final List<_GeoPoint> _cropOverridesAdded = [];
  final Set<int> _cropOverrideRemovedKeys = {}; // hash of rowIndex/colIndex to exclude from auto grid

  List<CropPlacement> _autoGrid = [];
  _EditMode _mode = _EditMode.trees;

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: '3D Farm Layout');
    _load();
  }

  Future<void> _load() async {
    final lats = widget.field.polygon.map((p) => p[0]).toList();
    final lngs = widget.field.polygon.map((p) => p[1]).toList();
    final centerLat = lats.reduce((a, b) => a + b) / lats.length;
    final centerLng = lngs.reduce((a, b) => a + b) / lngs.length;
    _geo = Farm3DGeometryService(centerLat: centerLat, centerLng: centerLng);

    setState(() => _loadingLabel = 'Fetching satellite imagery…');
    final imagery = await SatelliteImageryService.fetchForPolygon(
      polygon: widget.field.polygon,
    );
    if (imagery == null) {
      setState(() {
        _loading = false;
        _error = "Couldn't fetch satellite imagery for this field. Check your connection and try again.";
      });
      return;
    }

    setState(() => _loadingLabel = 'Scanning field with AI…');
    List<DetectedTree> detected;
    List<GeminiWellCandidate> geminiWells = [];
    final geminiScan = await GeminiSatelliteScanService.scan(imagery);
    if (geminiScan != null) {
      // Gemini actually looked at the image — prefer its read over the
      // color heuristic (it can recognize a pond/well, which the
      // heuristic fundamentally can't since water has no fixed color
      // signature the way live vegetation does).
      detected = geminiScan.trees;
      geminiWells = geminiScan.wells;
    } else {
      // No API key configured, or the call failed — fall back to the
      // offline heuristic for trees; wells stay manual-only, as before.
      setState(() => _loadingLabel = 'Scanning for trees…');
      detected = TreeDetectionService.detect(
        imagery: imagery,
        fieldPolygon: widget.field.polygon,
      );
    }

    setState(() => _loadingLabel = 'Laying out the crop grid…');
    final localPoly = _geo.projectPolygon(widget.field.polygon);
    final rowM = widget.field.rowSpacingM > 0 ? widget.field.rowSpacingM : 1.0;
    final plantM = widget.field.plantSpacingM > 0 ? widget.field.plantSpacingM : 1.0;
    final grid = _geo.buildGrid(localPoly, rowSpacingM: rowM, plantSpacingM: plantM);

    if (!mounted) return;
    setState(() {
      _imagery = imagery;
      _trees.addAll(detected.map((t) => _GeoPoint(t.lat, t.lng, radiusM: t.radiusM, detected: true)));
      _wells.addAll(geminiWells.map((w) => _GeoPoint(w.lat, w.lng)));
      _autoGrid = grid;
      _loading = false;
    });
  }

  void _handleTap(Offset localPos, Size imageSize) {
    if (_imagery == null) return;
    final scaleX = _imagery!.width / imageSize.width;
    final scaleY = _imagery!.height / imageSize.height;
    final px = localPos.dx * scaleX;
    final py = localPos.dy * scaleY;
    final geo = _imagery!.pixelToLatLng(px, py);

    switch (_mode) {
      case _EditMode.trees:
        final hit = _findNearby(_trees, geo.lat, geo.lng, imageSize, scaleX, scaleY);
        setState(() {
          if (hit != null) {
            _trees.remove(hit);
          } else {
            _trees.add(_GeoPoint(geo.lat, geo.lng, radiusM: 3.0, detected: false));
          }
        });
        break;
      case _EditMode.wells:
        final hit = _findNearby(_wells, geo.lat, geo.lng, imageSize, scaleX, scaleY);
        setState(() {
          if (hit != null) {
            _wells.remove(hit);
          } else {
            _wells.add(_GeoPoint(geo.lat, geo.lng));
          }
        });
        break;
      case _EditMode.crops:
        // Tap near an existing auto-grid point → toggle it out of the grid.
        // Tap empty ground → add a manual crop point there.
        final localP = _geo.project(geo.lat, geo.lng);
        CropPlacement? nearestAuto;
        double bestDist = 1e9;
        for (final p in _autoGrid) {
          final d = (p.x - localP.x) * (p.x - localP.x) + (p.z - localP.z) * (p.z - localP.z);
          if (d < bestDist) { bestDist = d; nearestAuto = p; }
        }
        final tapToleranceM = (widget.field.plantSpacingM > 0 ? widget.field.plantSpacingM : 1.0) * 0.6;
        if (nearestAuto != null && bestDist <= tapToleranceM * tapToleranceM) {
          setState(() => _cropOverrideRemovedKeys.add(Object.hash(nearestAuto!.rowIndex, nearestAuto.colIndex)));
        } else {
          final addedHit = _findNearby(_cropOverridesAdded, geo.lat, geo.lng, imageSize, scaleX, scaleY);
          setState(() {
            if (addedHit != null) {
              _cropOverridesAdded.remove(addedHit);
            } else {
              _cropOverridesAdded.add(_GeoPoint(geo.lat, geo.lng));
            }
          });
        }
        break;
    }
  }

  _GeoPoint? _findNearby(List<_GeoPoint> pts, double lat, double lng, Size imageSize, double scaleX, double scaleY) {
    // "Nearby" in screen pixels, tolerant to zoom level — ~18px on-screen.
    const tolPx = 18.0;
    for (final p in pts) {
      final off = _imagery!.latLngToPixel(p.lat, p.lng);
      final tapOff = _imagery!.latLngToPixel(lat, lng);
      final screenDist = ((off.dx - tapOff.dx) / scaleX).abs() + ((off.dy - tapOff.dy) / scaleY).abs();
      if (screenDist < tolPx * 1.4) return p;
    }
    return null;
  }

  void _enter3D() {
    final localPoly = _geo.projectPolygon(widget.field.polygon);
    final archetype = Farm3DGeometryService.archetypeFor(widget.field.crop);

    final finalCrops = <Map<String, dynamic>>[];
    for (final p in _autoGrid) {
      if (_cropOverrideRemovedKeys.contains(Object.hash(p.rowIndex, p.colIndex))) continue;
      finalCrops.add({'x': p.x, 'z': p.z, 'rot': p.rot, 'scale': p.scale, 'archetype': archetype});
    }
    for (final p in _cropOverridesAdded) {
      final lp = _geo.project(p.lat, p.lng);
      finalCrops.add({'x': lp.x, 'z': lp.z, 'rot': 0.0, 'scale': 1.0, 'archetype': archetype});
    }

    final finalTrees = _trees.map((t) {
      final lp = _geo.project(t.lat, t.lng);
      return {'x': lp.x, 'z': lp.z, 'radius': t.radiusM ?? 3.0, 'detected': t.detected};
    }).toList();

    final finalWells = _wells.map((w) {
      final lp = _geo.project(w.lat, w.lng);
      return {'x': lp.x, 'z': lp.z};
    }).toList();

    final polyPoints = localPoly.map((p) => {'x': p.x, 'z': p.z}).toList();

    String? textureDataUrl;
    if (_imagery != null) {
      final b64 = base64Encode(_imagery!.pngBytes);
      textureDataUrl = 'data:image/png;base64,$b64';
    }

    // Ground plane real-world size + offset (center of the imagery raster
    // relative to the field center, in local metres) so the texture lines
    // up correctly under the polygon/points, which were projected from
    // the field's own center, not the raster's center.
    double groundWidthM = 200, groundHeightM = 200, offX = 0, offZ = 0;
    if (_imagery != null) {
      final nw = _geo.project(_imagery!.north, _imagery!.west);
      final se = _geo.project(_imagery!.south, _imagery!.east);
      groundWidthM = (se.x - nw.x).abs();
      groundHeightM = (se.z - nw.z).abs();
      offX = (nw.x + se.x) / 2;
      offZ = (nw.z + se.z) / 2;
    }

    Navigator.of(context).push(MaterialPageRoute(builder: (_) => Farm3DViewScreen(
      fieldName: widget.field.name,
      groundTextureDataUrl: textureDataUrl,
      groundWidthM: groundWidthM,
      groundHeightM: groundHeightM,
      groundOffsetX: offX,
      groundOffsetZ: offZ,
      polygon: polyPoints,
      crops: finalCrops,
      trees: finalTrees,
      wells: finalWells,
    )));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        title: const TX('3D Farm Layout'),
      ),
      body: _loading
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(color: AppColors.primary),
                const SizedBox(height: 16),
                TX(_loadingLabel, style: const TextStyle(color: AppColors.textMedium)),
              ]),
            )
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.satellite_alt_outlined, size: 40, color: AppColors.textLight),
                      const SizedBox(height: 12),
                      TX(_error!, textAlign: TextAlign.center,
                          style: const TextStyle(color: AppColors.textMedium)),
                      const SizedBox(height: 16),
                      ElevatedButton(onPressed: _load, child: const TX('Retry')),
                    ]),
                  ),
                )
              : _buildReview(),
    );
  }

  Widget _buildReview() {
    return Column(children: [
      Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Row(children: [
          Expanded(child: TX(
            _mode == _EditMode.trees
                ? 'Tap to remove a detected tree, or tap empty ground to add one we missed.'
                : _mode == _EditMode.wells
                    ? 'Tap to place a well. Tap an existing well to remove it.'
                    : 'Tap a crop dot to remove it, or tap empty ground to add one.',
            style: const TextStyle(fontSize: 12.5, color: AppColors.textLight),
          )),
        ]),
      ),
      Expanded(
        child: _imagery == null
            ? const SizedBox.shrink()
            : LayoutBuilder(builder: (context, constraints) {
                final imageSize = Size(constraints.maxWidth, constraints.maxHeight);
                return GestureDetector(
                  onTapUp: (d) => _handleTap(d.localPosition, imageSize),
                  child: Stack(fit: StackFit.expand, children: [
                    Image.memory(_imagery!.pngBytes, fit: BoxFit.cover),
                    CustomPaint(
                      painter: _OverlayPainter(
                        imagery: _imagery!,
                        imageSize: imageSize,
                        trees: _trees,
                        wells: _wells,
                        autoGrid: _autoGrid,
                        removedKeys: _cropOverrideRemovedKeys,
                        addedCrops: _cropOverridesAdded,
                        geo: _geo,
                        mode: _mode,
                      ),
                    ),
                  ]),
                );
              }),
      ),
      Container(
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(children: [
          Row(children: [
            Expanded(child: _modeChip('🌳 Trees (${_trees.length})', _EditMode.trees)),
            const SizedBox(width: 8),
            Expanded(child: _modeChip('💧 Wells (${_wells.length})', _EditMode.wells)),
            const SizedBox(width: 8),
            Expanded(child: _modeChip('🌱 Crops', _EditMode.crops)),
          ]),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: _enter3D,
              icon: const Icon(Icons.threed_rotation_rounded),
              label: const TX('Enter 3D Farm', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ]),
      ),
    ]);
  }

  Widget _modeChip(String label, _EditMode m) {
    final selected = _mode == m;
    return GestureDetector(
      onTap: () => setState(() => _mode = m),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary.withOpacity(0.12) : AppColors.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? AppColors.primary : AppColors.borderLight),
        ),
        alignment: Alignment.center,
        child: TX(label, style: TextStyle(
          fontSize: 12.5,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          color: selected ? AppColors.primary : AppColors.textMedium,
        )),
      ),
    );
  }
}

class _GeoPoint {
  final double lat, lng;
  final double? radiusM;
  final bool detected;
  _GeoPoint(this.lat, this.lng, {this.radiusM, this.detected = false});
}

class _OverlayPainter extends CustomPainter {
  final StitchedImagery imagery;
  final Size imageSize;
  final List<_GeoPoint> trees;
  final List<_GeoPoint> wells;
  final List<CropPlacement> autoGrid;
  final Set<int> removedKeys;
  final List<_GeoPoint> addedCrops;
  final Farm3DGeometryService geo;
  final _EditMode mode;

  _OverlayPainter({
    required this.imagery,
    required this.imageSize,
    required this.trees,
    required this.wells,
    required this.autoGrid,
    required this.removedKeys,
    required this.addedCrops,
    required this.geo,
    required this.mode,
  });

  Offset _toScreen(double lat, double lng) {
    final px = imagery.latLngToPixel(lat, lng);
    return Offset(px.dx / imagery.width * imageSize.width, px.dy / imagery.height * imageSize.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Crop grid dots — small and unobtrusive.
    if (mode == _EditMode.crops) {
      final dotPaint = Paint()..color = Colors.white.withOpacity(0.85);
      final removedPaint = Paint()..color = Colors.red.withOpacity(0.55);
      for (final p in autoGrid) {
        final removed = removedKeys.contains(Object.hash(p.rowIndex, p.colIndex));
        final inv = geo.unproject(p.x, p.z);
        final off = _toScreen(inv.lat, inv.lng);
        canvas.drawCircle(off, 2.2, removed ? removedPaint : dotPaint);
      }
      for (final a in addedCrops) {
        final off = _toScreen(a.lat, a.lng);
        canvas.drawCircle(off, 4, Paint()..color = AppColors.primary);
        canvas.drawCircle(off, 4, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 1.5);
      }
    }

    // Trees — green = auto-detected, orange = manually added
    if (mode == _EditMode.trees) {
      for (final t in trees) {
        final off = _toScreen(t.lat, t.lng);
        final baseColor = t.detected ? Colors.green : Colors.orange;
        canvas.drawCircle(off, 8, Paint()..style = PaintingStyle.fill..color = baseColor.withOpacity(0.35));
        canvas.drawCircle(off, 8, Paint()..style = PaintingStyle.stroke..strokeWidth = 2
            ..color = t.detected ? Colors.green.shade700 : Colors.orange.shade800);
      }
    }

    // Wells
    if (mode == _EditMode.wells) {
      for (final w in wells) {
        final off = _toScreen(w.lat, w.lng);
        canvas.drawCircle(off, 8, Paint()..color = Colors.blue.withOpacity(0.35));
        canvas.drawCircle(off, 8, Paint()..color = Colors.blue.shade800..style = PaintingStyle.stroke..strokeWidth = 2);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _OverlayPainter oldDelegate) => true;
}
