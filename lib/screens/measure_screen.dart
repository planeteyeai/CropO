import 'dart:math';
import '../utils/mixpanel_events.dart';
import '../services/path_log_service.dart';
import '../services/api_service.dart';
import 'package:flutter/material.dart';
import '../constants/app_strings.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../widgets/crop_field_overlay.dart';

import '../widgets/tx.dart';
import '../utils/mixpanel_events.dart';
// ══════════════════════════════════════════════════════════════════════════
//  MeasureScreen — tap-to-measure field tools
//
//  Tools:
//  1. Distance  — tap two or more points, shows cumulative distance in metres
//  2. Area      — tap 3+ points, shows enclosed area in m² and acres
//  3. Tractor   — mark tractor path (rows), shows total path length
//  4. Spacing   — tap two plants, shows distance between them
// ══════════════════════════════════════════════════════════════════════════

enum _MeasureTool { distance, area, tractor, spacing }

class MeasureScreen extends StatefulWidget {
  final LatLng             fieldCenter;
  final double             initialZoom;
  final String             tileUrl;
  final String             fieldName;
  final List<List<double>> polygon;
  final String             crop;
  final double             rowSpacingM;
  final double             plantSpacingM;
  final String?            plantationDate;

  const MeasureScreen({
    super.key,
    required this.fieldCenter,
    required this.initialZoom,
    required this.tileUrl,
    required this.fieldName,
    required this.polygon,
    required this.crop,
    this.rowSpacingM    = 0.0,
    this.plantSpacingM  = 0.0,
    this.plantationDate,
  });

  @override
  State<MeasureScreen> createState() => _MeasureScreenState();
}

class _MeasureScreenState extends State<MeasureScreen>
    with SingleTickerProviderStateMixin {

  _MeasureTool _tool = _MeasureTool.distance;
  final List<LatLng> _points = [];
  final MapController _mapCtrl = MapController();
  final List<_SavedMeasurement> _saved = [];  // saved measurements list
  bool _showSaved = false;

  late AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Measure Tool');
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  // ── Undo last point ────────────────────────────────────────────────────────
  void _undoLast() {
    if (_points.isEmpty) return;
    setState(() => _points.removeLast());
  }

  // ── Save current measurement ─────────────────────────────────────────────
  void _saveMeasurement() {
    if (_points.length < 2) return;
    final label = _tool == _MeasureTool.area
        ? _fmtArea(_areaSqM)
        : _fmtDist(_totalDistM);
    final now = DateTime.now();
    final name = '${_labelFor(_tool)} ${_saved.length + 1}';
    setState(() {
      _saved.add(_SavedMeasurement(
        tool:   _tool,
        points: List.from(_points),
        label:  label,
        name:   name,
        time:   now,
      ));
    });
    // Persist to path log (distance & tractor paths only — not area)
    if (_tool == _MeasureTool.distance || _tool == _MeasureTool.tractor) {
      PathLogService.savePath(PathLogEntry(
        id:         '${now.millisecondsSinceEpoch}',
        timestamp:  now,
        distanceM:  _totalDistM,
        points:     _points.map((p) => [p.latitude, p.longitude]).toList(),
        label:      name,
      ));
      // Upload path points to backend travel-location API (fire-and-forget)
      final travelPoints = _points.asMap().entries.map((e) {
        return TravelLocationPoint(
          lat:        e.value.latitude,
          lon:        e.value.longitude,
          recordedAt: now.subtract(Duration(seconds: (_points.length - 1 - e.key) * 3)),
        );
      }).toList();
      TravelLocationService.postBatch(travelPoints);
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${tr('Saved: ')}$label', style: const TextStyle(fontWeight: FontWeight.w700)),
      backgroundColor: _toolColor,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.all(16),
    ));
  }

  // ── Haversine distance between two LatLngs (metres) ─────────────────────
  double _distM(LatLng a, LatLng b) {
    const R = 6371000.0;
    final lat1 = a.latitude  * pi / 180;
    final lat2 = b.latitude  * pi / 180;
    final dLat = (b.latitude  - a.latitude)  * pi / 180;
    final dLon = (b.longitude - a.longitude) * pi / 180;
    final s = sin(dLat / 2) * sin(dLat / 2) +
              cos(lat1) * cos(lat2) *
              sin(dLon / 2) * sin(dLon / 2);
    return R * 2 * atan2(sqrt(s), sqrt(1 - s));
  }

  // ── Total path length (sum of all segments) ──────────────────────────────
  double get _totalDistM {
    if (_points.length < 2) return 0;
    double d = 0;
    for (int i = 1; i < _points.length; i++) {
      d += _distM(_points[i - 1], _points[i]);
    }
    return d;
  }

  // ── Shoelace formula for polygon area (m²) ───────────────────────────────
  double get _areaSqM {
    if (_points.length < 3) return 0;
    // Convert to approximate metres using equirectangular projection
    final refLat = _points.first.latitude * pi / 180;
    final xs = _points.map((p) => p.longitude * cos(refLat) * 111319.5).toList();
    final ys = _points.map((p) => p.latitude  * 111319.5).toList();
    double area = 0;
    final n = xs.length;
    for (int i = 0; i < n; i++) {
      final j = (i + 1) % n;
      area += xs[i] * ys[j];
      area -= xs[j] * ys[i];
    }
    return area.abs() / 2.0;
  }

  String _fmtDist(double m) {
    if (m < 1)    return '${(m * 100).toStringAsFixed(0)} cm';
    if (m < 1000) return '${m.toStringAsFixed(1)} m';
    return '${(m / 1000).toStringAsFixed(3)} km';
  }

  String _fmtArea(double sqm) {
    final acres  = sqm / 4046.86;
    final hectares = sqm / 10000;
    if (sqm < 100) return '${sqm.toStringAsFixed(1)} m²';
    return '${sqm.toStringAsFixed(0)} m²  ·  ${acres.toStringAsFixed(3)} acres  ·  ${hectares.toStringAsFixed(3)} ha';
  }

  Color get _toolColor {
    switch (_tool) {
      case _MeasureTool.distance: return const Color(0xFF0288D1);
      case _MeasureTool.area:     return const Color(0xFF2E7D32);
      case _MeasureTool.tractor:  return const Color(0xFFFF6F00);
      case _MeasureTool.spacing:  return const Color(0xFF7B1FA2);
    }
  }

  IconData get _toolIcon {
    switch (_tool) {
      case _MeasureTool.distance: return Icons.straighten_rounded;
      case _MeasureTool.area:     return Icons.crop_free_rounded;
      case _MeasureTool.tractor:  return Icons.agriculture_rounded;
      case _MeasureTool.spacing:  return Icons.compare_arrows_rounded;
    }
  }

  String get _toolLabel {
    switch (_tool) {
      case _MeasureTool.distance: return 'Distance';
      case _MeasureTool.area:     return 'Area';
      case _MeasureTool.tractor:  return 'Tractor Path';
      case _MeasureTool.spacing:  return 'Plant Spacing';
    }
  }

  String get _toolHint {
    switch (_tool) {
      case _MeasureTool.distance: return 'Tap points on the map to measure distance';
      case _MeasureTool.area:     return 'Tap 3+ points to measure enclosed area';
      case _MeasureTool.tractor:  return 'Tap to mark tractor row path';
      case _MeasureTool.spacing:  return 'Tap 2 plants to measure spacing between them';
    }
  }

  // ── Result card content ──────────────────────────────────────────────────
  Widget _resultContent() {
    final n = _points.length;
    switch (_tool) {
      case _MeasureTool.distance:
      case _MeasureTool.tractor:
        if (n < 2) {
          return Text(AppStrings.of(context).tapPoints,
              style: TextStyle(color: _toolColor.withOpacity(0.7),
                  fontSize: 14, fontWeight: FontWeight.w600));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TX(_fmtDist(_totalDistM),
              style: TextStyle(color: _toolColor, fontSize: 22,
                  fontWeight: FontWeight.w900)),
          if (n > 2)
            Text('$n${tr(' points · ')}${n - 1}${tr(' segments')}',
                style: const TextStyle(color: Colors.white54, fontSize: 13)),
        ]);

      case _MeasureTool.spacing:
        if (n < 2) {
          return Text(AppStrings.of(context).tapTwoPlants,
              style: TextStyle(color: _toolColor.withOpacity(0.7),
                  fontSize: 14, fontWeight: FontWeight.w600));
        }
        final d = _distM(_points[0], _points[1]);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TX(_fmtDist(d),
              style: TextStyle(color: _toolColor, fontSize: 22,
                  fontWeight: FontWeight.w900)),
          const TX('between 2 points',
              style: TextStyle(color: Colors.white54, fontSize: 13)),
        ]);

      case _MeasureTool.area:
        if (n < 3) {
          return Text('${tr('Tap ')}${3 - n}${tr(' more point')}${(3 - n) == 1 ? '' : 's'}',
              style: TextStyle(color: _toolColor.withOpacity(0.7),
                  fontSize: 14, fontWeight: FontWeight.w600));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TX(_fmtArea(_areaSqM),
              style: TextStyle(color: _toolColor, fontSize: 16,
                  fontWeight: FontWeight.w900)),
          Text('$n${tr('-point polygon')}',
              style: const TextStyle(color: Colors.white54, fontSize: 13)),
        ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1B12),
      body: Stack(children: [

        // ── Map ─────────────────────────────────────────────────────────
        FlutterMap(
          mapController: _mapCtrl,
          options: MapOptions(
            initialCenter: widget.fieldCenter,
            initialZoom:   widget.initialZoom,
            maxZoom: 22,
            onTap: (_, latlng) {
              setState(() {
                // Spacing tool: only 2 points
                if (_tool == _MeasureTool.spacing && _points.length >= 2) {
                  _points.clear();
                }
                _points.add(latlng);
              });
            },
          ),
          children: [
            TileLayer(urlTemplate: widget.tileUrl, maxZoom: 22),

            // ── Field polygon outline ────────────────────────────────
            if (widget.polygon.length >= 3)
              PolygonLayer(polygons: [
                Polygon(
                  points: widget.polygon
                      .map((p) => LatLng(p[0], p[1])).toList(),
                  color:             const Color(0xFF43A047).withOpacity(0.10),
                  borderColor:       const Color(0xFF43A047).withOpacity(0.85),
                  borderStrokeWidth: 2.0,
                ),
              ]),

            // ── Crop animation overlay ───────────────────────────────
            if (widget.polygon.length >= 3)
              CropFieldLayer(
                key:            ValueKey('measure_crops_${widget.fieldName}'),
                polygon:        widget.polygon
                    .map((p) => LatLng(p[0], p[1])).toList(),
                cropType:       widget.crop,
                fieldName:      widget.fieldName,
                fieldId:        widget.fieldName,
                windSpeedMs:    1.5,
                windDeg:        270.0,
                heatmapActive:  false,
                rowSpacingM:    widget.rowSpacingM,
                plantSpacingM:  widget.plantSpacingM,
                plantationDate: widget.plantationDate,
              ),

            // ── Polygon fill (area tool) ─────────────────────────────
            if (_tool == _MeasureTool.area && _points.length >= 3)
              PolygonLayer(polygons: [
                Polygon(
                  points: _points,
                  color:        _toolColor.withOpacity(0.15),
                  borderColor:  _toolColor.withOpacity(0.70),
                  borderStrokeWidth: 2.0,
                ),
              ]),

            // ── Polyline (distance / tractor) ───────────────────────
            if ((_tool == _MeasureTool.distance ||
                 _tool == _MeasureTool.tractor) &&
                _points.length >= 2)
              PolylineLayer(polylines: [
                // White border (behind)
                Polyline(
                  points:      _points,
                  color:       Colors.white.withOpacity(0.60),
                  strokeWidth: _tool == _MeasureTool.tractor ? 5.5 : 4.5,
                ),
                // Colored fill (on top)
                Polyline(
                  points:      _points,
                  color:       _toolColor,
                  strokeWidth: _tool == _MeasureTool.tractor ? 3.5 : 2.5,
                  isDotted:    _tool == _MeasureTool.tractor,
                ),
              ]),

            // ── Spacing line ─────────────────────────────────────────
            if (_tool == _MeasureTool.spacing && _points.length == 2)
              PolylineLayer(polylines: [
                Polyline(
                  points:      _points,
                  color:       Colors.white.withOpacity(0.50),
                  strokeWidth: 3.5,
                ),
                Polyline(
                  points:      _points,
                  color:       _toolColor,
                  strokeWidth: 2.0,
                  isDotted:    true,
                ),
              ]),

            // ── Point markers ────────────────────────────────────────
            MarkerLayer(markers: _points.asMap().entries.map((e) {
              final i = e.key;
              final pt = e.value;
              final isFirst = i == 0;
              final isLast  = i == _points.length - 1;
              return Marker(
                point:  pt,
                width:  28, height: 28,
                child: AnimatedBuilder(
                  animation: _pulseCtrl,
                  builder: (_, __) => Transform.scale(
                    scale: isLast ? (0.85 + _pulseCtrl.value * 0.15) : 1.0,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isFirst
                            ? Colors.white
                            : isLast ? _toolColor : _toolColor.withOpacity(0.75),
                        border: Border.all(color: _toolColor, width: 2.5),
                        boxShadow: [BoxShadow(
                          color: _toolColor.withOpacity(0.40),
                          blurRadius: 8)],
                      ),
                      child: Center(
                        child: TX('${i + 1}',
                          style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w900,
                            color: isFirst ? _toolColor : Colors.white)),
                      ),
                    ),
                  ),
                ),
              );
            }).toList()),
          ],
        ),

        // ── Top bar ─────────────────────────────────────────────────────
        Positioned(
          top: 0, left: 0, right: 0,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Row(children: [
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(
                    width: 40, height: 40,
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.65),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white24)),
                    child: const Icon(Icons.arrow_back_rounded,
                        color: Colors.white, size: 20),
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.white24)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_toolIcon, color: _toolColor, size: 16),
                    const SizedBox(width: 8),
                    TX(_toolLabel,
                        style: TextStyle(color: _toolColor,
                            fontWeight: FontWeight.w800, fontSize: 14)),
                    const SizedBox(width: 6),
                    TX('· ${widget.fieldName}',
                        style: const TextStyle(color: Colors.white54, fontSize: 13)),
                  ]),
                ),
                const Spacer(),
                // Undo last point
                if (_points.isNotEmpty)
                  GestureDetector(
                    onTap: _undoLast,
                    child: Container(
                      width: 36, height: 36,
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.55),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white24)),
                      child: const Icon(Icons.undo_rounded, color: Colors.white70, size: 18),
                    ),
                  ),
                // Save measurement
                if (_points.length >= 2)
                  GestureDetector(
                    onTap: _saveMeasurement,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        color: _toolColor.withOpacity(0.20),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: _toolColor.withOpacity(0.50))),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.bookmark_add_outlined, color: _toolColor, size: 15),
                        const SizedBox(width: 4),
                        Text(AppStrings.of(context).save, style: TextStyle(color: _toolColor,
                            fontWeight: FontWeight.w700, fontSize: 14)),
                      ]),
                    ),
                  ),
                // Saved list toggle
                if (_saved.isNotEmpty)
                  GestureDetector(
                    onTap: () => setState(() => _showSaved = !_showSaved),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.10),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white24)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.bookmarks_outlined, color: Colors.white70, size: 15),
                        const SizedBox(width: 4),
                        TX('${_saved.length}', style: const TextStyle(
                            color: Colors.white70, fontWeight: FontWeight.w700, fontSize: 14)),
                      ]),
                    ),
                  ),
                // Clear
                if (_points.isNotEmpty)
                  GestureDetector(
                    onTap: () => setState(() => _points.clear()),
                    child: Container(
                      width: 36, height: 36,
                      decoration: BoxDecoration(
                        color: Colors.red.withOpacity(0.20),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.red.withOpacity(0.50))),
                      child: const Icon(Icons.delete_outline_rounded,
                          color: Colors.red, size: 18),
                    ),
                  ),
              ]),
            ),
          ),
        ),

        // ── Tool selector bar ────────────────────────────────────────────
        Positioned(
          top: 80, left: 12, right: 12,
          child: SafeArea(
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.75),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white12)),
              child: Row(children: [
                for (final tool in _MeasureTool.values)
                  Expanded(child: _toolBtn(tool)),
              ]),
            ),
          ),
        ),

        // ── Result card ──────────────────────────────────────────────────
        Positioned(
          bottom: 24, left: 16, right: 16,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            decoration: BoxDecoration(
              color: const Color(0xFF0D1B12).withOpacity(0.95),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _toolColor.withOpacity(0.40)),
              boxShadow: [BoxShadow(
                color: _toolColor.withOpacity(0.15),
                blurRadius: 20, offset: const Offset(0, 4))],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  Icon(_toolIcon, color: _toolColor, size: 16),
                  const SizedBox(width: 8),
                  TX(_toolLabel.toUpperCase(),
                      style: TextStyle(color: _toolColor, fontSize: 12,
                          fontWeight: FontWeight.w900, letterSpacing: 1)),
                  const Spacer(),
                  Text('${_points.length}${tr(' point')}${_points.length == 1 ? '' : 's'}',
                      style: const TextStyle(color: Colors.white38, fontSize: 12)),
                ]),
                const SizedBox(height: 8),
                _resultContent(),
                const SizedBox(height: 6),
                TX(_toolHint,
                    style: const TextStyle(color: Colors.white30, fontSize: 12)),
                // Irrigation estimate for area tool
                if (_tool == _MeasureTool.area && _points.length >= 3) ...[
                  const SizedBox(height: 8),
                  const Divider(color: Colors.white12, height: 1),
                  const SizedBox(height: 8),
                  Text('${tr('💧 Drip irrigation est: ')}${(_areaSqM * 4.5 / 1000).toStringAsFixed(1)}${tr(' kL/day')}',
                      style: const TextStyle(color: Color(0xFF29B6F6),
                          fontSize: 13, fontWeight: FontWeight.w700)),
                  Text('${tr('🌿 Sprinkler est: ')}${(_areaSqM * 6.0 / 1000).toStringAsFixed(1)}${tr(' kL/day')}',
                      style: const TextStyle(color: Color(0xFF66BB6A),
                          fontSize: 13, fontWeight: FontWeight.w600)),
                ],
              ],
            ),
          ),
        ),

        // ── Saved measurements panel ─────────────────────────────────────
        if (_showSaved && _saved.isNotEmpty)
          Positioned(
            bottom: 150, left: 16, right: 16,
            child: Container(
              constraints: const BoxConstraints(maxHeight: 220),
              decoration: BoxDecoration(
                color: const Color(0xFF0D1B12).withOpacity(0.97),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white12),
                boxShadow: [BoxShadow(
                  color: Colors.black.withOpacity(0.30),
                  blurRadius: 20)],
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Row(children: [
                    const Icon(Icons.bookmarks_outlined,
                        color: Colors.white70, size: 16),
                    const SizedBox(width: 8),
                    Text(AppStrings.of(context).savedMeasurements,
                        style: const TextStyle(color: Colors.white,
                            fontWeight: FontWeight.w800, fontSize: 14)),
                    const Spacer(),
                    GestureDetector(
                      onTap: () => setState(() => _showSaved = false),
                      child: const Icon(Icons.close, color: Colors.white38, size: 18)),
                  ]),
                ),
                const Divider(color: Colors.white12, height: 1),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: _saved.length,
                    itemBuilder: (_, i) {
                      final s = _saved[_saved.length - 1 - i]; // newest first
                      final c = _colorFor(s.tool);
                      return ListTile(
                        dense: true,
                        leading: Icon(_iconFor(s.tool), color: c, size: 18),
                        title: TX(s.name, style: const TextStyle(
                            color: Colors.white, fontSize: 14,
                            fontWeight: FontWeight.w700)),
                        subtitle: TX(s.label, style: TextStyle(
                            color: c, fontSize: 13, fontWeight: FontWeight.w600)),
                        trailing: GestureDetector(
                          onTap: () => setState(() => _saved.removeAt(_saved.length - 1 - i)),
                          child: const Icon(Icons.delete_outline,
                              color: Colors.red, size: 16)),
                      );
                    },
                  ),
                ),
              ]),
            ),
          ),

      ]),
    );
  }

  Widget _toolBtn(_MeasureTool tool) {
    final selected = _tool == tool;
    final color = _colorFor(tool);
    final icon  = _iconFor(tool);
    final label = _labelFor(tool);

    return GestureDetector(
      onTap: () => setState(() { _tool = tool; _points.clear(); }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color:  selected ? color.withOpacity(0.20) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? color.withOpacity(0.60) : Colors.transparent),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: selected ? color : Colors.white38, size: 18),
          const SizedBox(height: 3),
          TX(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: selected ? color : Colors.white38,
                  fontSize: 12, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }

  Color  _colorFor(_MeasureTool t) {
    switch (t) {
      case _MeasureTool.distance: return const Color(0xFF0288D1);
      case _MeasureTool.area:     return const Color(0xFF2E7D32);
      case _MeasureTool.tractor:  return const Color(0xFFFF6F00);
      case _MeasureTool.spacing:  return const Color(0xFF7B1FA2);
    }
  }

  IconData _iconFor(_MeasureTool t) {
    switch (t) {
      case _MeasureTool.distance: return Icons.straighten_rounded;
      case _MeasureTool.area:     return Icons.crop_free_rounded;
      case _MeasureTool.tractor:  return Icons.agriculture_rounded;
      case _MeasureTool.spacing:  return Icons.compare_arrows_rounded;
    }
  }

  String _labelFor(_MeasureTool t) {
    switch (t) {
      case _MeasureTool.distance: return 'Distance';
      case _MeasureTool.area:     return 'Area';
      case _MeasureTool.tractor:  return 'Tractor';
      case _MeasureTool.spacing:  return 'Spacing';
    }
  }
}

// ── Saved measurement data class ──────────────────────────────────────────
class _SavedMeasurement {
  final _MeasureTool   tool;
  final List<LatLng>   points;
  final String         label;  // formatted value e.g. "48.3 m²  ·  0.012 acres"
  final String         name;   // user-visible name e.g. "Area 1"
  final DateTime       time;

  const _SavedMeasurement({
    required this.tool,
    required this.points,
    required this.label,
    required this.name,
    required this.time,
  });
}
