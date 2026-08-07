import 'dart:math';
import 'package:flutter/material.dart';
import '../constants/app_constants.dart' show SoilData;
import '../services/soil_param_api.dart';

import '../widgets/tx.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  SOIL 3D PANEL
//
//  Replaces the card-grid Soil Nutrients screen with a rotatable 3D block
//  shaped like the field's actual registered polygon (extruded downward
//  into a soil profile), surrounded by bouncing bubbles for N, P, K, CEC,
//  pH, and OC. Tapping a bubble opens the full detail (current value,
//  trend, tier) for that nutrient.
//
//  Data: real, same sources the old screen used —
//    N/P/K + 3-month trend  → SoilParamApi.fetchNpk      (SoilNpkResult)
//    pH/CEC/OC + trend      → SoilParamApi.fetchAnalysis (SoilAnalysisResult)
//  Falls back to widget.soilData (registration-time snapshot) if the live
//  API hasn't returned yet, same as the old screen did.
//
//  Tiers (Excellent/Good/Average/Poor) are a 4-band extension of the exact
//  same value/max reference table already used elsewhere in this app for
//  the 3-band (UP/MED/DOWN) nutrient cards — same max per nutrient
//  (N 500, P 200, K 400, CEC 60, pH 14, OC 20), just one more threshold
//  band since the ask here was specifically for 4 tiers.
//
//  Honest caveat on the "3D" part: Flutter has no supported real-time 3D
//  engine, so this is hand-rolled — real 3D rotation matrices + a weak
//  perspective projection drawn with CustomPainter, not a loaded 3D model.
//  It rotates a real shape in real 3D space; it just can't be visually
//  test-rendered from here, so the depth-ordering/rotation direction is
//  the one part worth a close look on a real device.
// ═══════════════════════════════════════════════════════════════════════════

class Soil3DPanel extends StatefulWidget {
  final SoilData soilData;
  final VoidCallback onClose;
  final List<List<double>> polygon;
  final List<double> center;
  final String plotName;
  final String? plantationDate;
  /// Kept for signature-compatibility with the old SoilPanel call sites —
  /// not used here (the 3D view has no separate "sections" to scroll to).
  final String initialSection;

  const Soil3DPanel({
    super.key,
    required this.soilData,
    required this.onClose,
    this.plotName = '',
    this.polygon = const [],
    this.center = const [20.5937, 78.9629],
    this.plantationDate,
    this.initialSection = 'npk',
  });

  @override
  State<Soil3DPanel> createState() => _Soil3DPanelState();
}

class _Vec3 {
  final double x, y, z;
  const _Vec3(this.x, this.y, this.z);
  _Vec3 operator -(_Vec3 o) => _Vec3(x - o.x, y - o.y, z - o.z);
}

class _NutrientInfo {
  final String key;      // 'N','P','K','CEC','pH','OC'
  final String label;
  final String emoji;
  final double value;
  final double max;      // same reference ceiling used by the existing cards
  final String unit;
  final List<double> trend;
  final List<String> trendDates;
  const _NutrientInfo({
    required this.key,
    required this.label,
    required this.emoji,
    required this.value,
    required this.max,
    required this.unit,
    this.trend = const [],
    this.trendDates = const [],
  });

  double get pct => max <= 0 ? 0 : (value / max).clamp(0.0, 1.0);

  String get tier {
    final p = pct;
    if (p > 0.8) return 'Excellent';
    if (p > 0.6) return 'Good';
    if (p > 0.3) return 'Average';
    return 'Poor';
  }

  Color get tierColor {
    final p = pct;
    if (p > 0.8) return const Color(0xFF2E7D32);
    if (p > 0.6) return const Color(0xFF66BB6A);
    if (p > 0.3) return const Color(0xFFF59E0B);
    return const Color(0xFFEF4444);
  }

  String get requirementNote {
    switch (tier) {
      case 'Excellent':
        return '$label is at an ideal level for healthy, vigorous crop growth. No action needed right now.';
      case 'Good':
        return '$label is in a solid range. Minor top-ups over the season can push it toward ideal.';
      case 'Average':
        return '$label is below target. Consider a nutrient plan or amendment to bring this up over the next few weeks.';
      default:
        return '$label is low. This is worth prioritising — a targeted fertiliser/amendment plan is recommended soon.';
    }
  }
}

class _Soil3DPanelState extends State<Soil3DPanel>
    with TickerProviderStateMixin {
  SoilNpkResult? _npkData;
  SoilAnalysisResult? _analysisData;
  bool _loading = true;

  // Rotation state — yaw spins freely (the "360°" turntable spin), pitch is
  // clamped so the camera never flips fully flat or fully edge-on.
  double _yaw = 0.6;
  double _pitch = 0.62;

  late final AnimationController _bobCtrl;      // bubble float/bounce loop
  late final AnimationController _autoSpinCtrl; // gentle idle auto-rotate

  @override
  void initState() {
    super.initState();
    _bobCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 3))
      ..repeat();
    _autoSpinCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 40))
      ..repeat();
    _autoSpinCtrl.addListener(() {
      if (!_dragging) setState(() => _yaw += 0.0006);
    });
    if (widget.plotName.isNotEmpty) {
      _fetchAll();
    } else {
      setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _bobCtrl.dispose();
    _autoSpinCtrl.dispose();
    super.dispose();
  }

  bool _dragging = false;

  Future<void> _fetchAll() async {
    setState(() => _loading = true);
    final today = DateTime.now().toString().split(' ')[0];
    final pDate = widget.plantationDate?.trim();
    final plantationForApi = (pDate != null && pDate.isNotEmpty) ? pDate : null;
    try {
      final r = await SoilParamApi.fetchNpk(
          plotName: widget.plotName, plantationDate: plantationForApi, endDate: today);
      if (mounted) setState(() => _npkData = r);
    } catch (_) {}
    try {
      final r = await SoilParamApi.fetchAnalysis(
          plotName: widget.plotName, plantationDate: plantationForApi, date: today);
      if (mounted) setState(() => _analysisData = r);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  List<_NutrientInfo> get _nutrients {
    final npk = _npkData;
    final an = _analysisData;
    return [
      _NutrientInfo(
          key: 'N', label: tr('Nitrogen'), emoji: '🔋',
          value: npk?.soilN ?? widget.soilData.nitrogen, max: 500, unit: 'mg/kg',
          trend: npk?.nitrogenTrend ?? const [], trendDates: npk?.trendDates ?? const []),
      _NutrientInfo(
          key: 'P', label: tr('Phosphorus'), emoji: '💎',
          value: npk?.soilP ?? widget.soilData.phosphorus, max: 200, unit: 'mg/kg',
          trend: npk?.phosphorusTrend ?? const [], trendDates: npk?.trendDates ?? const []),
      _NutrientInfo(
          key: 'K', label: tr('Potassium'), emoji: '⚡',
          value: npk?.soilK ?? widget.soilData.potassium, max: 400, unit: 'mg/kg',
          trend: npk?.potassiumTrend ?? const [], trendDates: npk?.trendDates ?? const []),
      _NutrientInfo(
          key: 'CEC', label: tr('CEC'), emoji: '🧲',
          value: an?.cec ?? widget.soilData.cec, max: 60, unit: 'cmol/kg',
          trend: an?.cecTrend ?? const [], trendDates: an?.trendDates ?? const []),
      _NutrientInfo(
          key: 'pH', label: tr('pH'), emoji: '🧪',
          value: an?.ph ?? widget.soilData.ph, max: 14, unit: '',
          trend: an?.phTrend ?? const [], trendDates: an?.trendDates ?? const []),
      _NutrientInfo(
          key: 'OC', label: tr('Organic Carbon'), emoji: '🍂',
          value: an?.oc ?? widget.soilData.oc, max: 20, unit: '%',
          trend: an?.ocTrend ?? const [], trendDates: an?.trendDates ?? const []),
    ];
  }

  double get _overallScore {
    final list = _nutrients;
    if (list.isEmpty) return 0;
    return list.map((n) => n.pct).reduce((a, b) => a + b) / list.length;
  }

  // ── Real field polygon → local flat-earth XY (metres), normalised ──────
  List<Offset> _footprint() {
    if (widget.polygon.length < 3) {
      // No polygon on record — fall back to a simple rectangle so the
      // view still renders something sensible instead of nothing.
      return const [
        Offset(-70, -50), Offset(70, -50), Offset(70, 50), Offset(-70, 50),
      ];
    }
    final lat0 = widget.center.isNotEmpty ? widget.center[0] : widget.polygon.first[0];
    final lon0 = widget.center.length > 1 ? widget.center[1] : widget.polygon.first[1];
    const metersPerDegLat = 111320.0;
    final lonScale = cos(lat0 * pi / 180) * metersPerDegLat;
    final pts = widget.polygon.map((p) {
      final y = (p[0] - lat0) * metersPerDegLat;
      final x = (p[1] - lon0) * lonScale;
      return Offset(x, y);
    }).toList();
    // Normalise to fit within a fixed ~140-unit box, preserving aspect.
    final minX = pts.map((p) => p.dx).reduce(min);
    final maxX = pts.map((p) => p.dx).reduce(max);
    final minY = pts.map((p) => p.dy).reduce(min);
    final maxY = pts.map((p) => p.dy).reduce(max);
    final w = (maxX - minX).abs().clamp(1.0, double.infinity);
    final h = (maxY - minY).abs().clamp(1.0, double.infinity);
    final scale = 140.0 / max(w, h);
    final cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;
    return pts.map((p) => Offset((p.dx - cx) * scale, (p.dy - cy) * scale)).toList();
  }

  void _openDetail(_NutrientInfo n) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _NutrientDetailSheet(info: n),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nutrients = _nutrients;
    final score = _overallScore;
    return Scaffold(
      backgroundColor: const Color(0xFF0B1512),
      body: SafeArea(
        child: Column(children: [
          _header(score),
          Expanded(
            child: Stack(children: [
              // ── Rotatable 3D block ────────────────────────────────
              Positioned.fill(
                child: GestureDetector(
                  onPanStart: (_) => _dragging = true,
                  onPanEnd: (_) => _dragging = false,
                  onPanUpdate: (d) {
                    setState(() {
                      _yaw += d.delta.dx * 0.012;
                      _pitch = (_pitch - d.delta.dy * 0.010).clamp(0.28, 1.15);
                    });
                  },
                  child: AnimatedBuilder(
                    animation: _bobCtrl,
                    builder: (context, _) => CustomPaint(
                      painter: _Soil3DPainter(
                        footprint: _footprint(),
                        yaw: _yaw,
                        pitch: _pitch,
                        score: score,
                      ),
                      child: Container(),
                    ),
                  ),
                ),
              ),
              if (_loading)
                const Positioned(
                  top: 8, left: 0, right: 0,
                  child: Center(child: TX('Loading live soil data…',
                      style: TextStyle(color: Colors.white38, fontSize: 12))),
                ),
              // ── Bouncing nutrient bubbles ─────────────────────────
              AnimatedBuilder(
                animation: _bobCtrl,
                builder: (context, _) => Stack(
                  children: List.generate(nutrients.length, (i) {
                    final n = nutrients[i];
                    final angle = (2 * pi * i / nutrients.length) + _yaw * 0.3;
                    final phase = _bobCtrl.value * 2 * pi + i * (2 * pi / nutrients.length);
                    final bob = sin(phase) * 10;
                    return _OrbitBubble(
                      angle: angle,
                      bob: bob,
                      info: n,
                      onTap: () => _openDetail(n),
                    );
                  }),
                ),
              ),
              Positioned(
                left: 0, right: 0, bottom: 10,
                child: Center(
                  child: TX('Drag to rotate 360° · tap a bubble for details',
                      style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 11.5)),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _header(double score) {
    final pct = (score * 100).round();
    final color = score > 0.8
        ? const Color(0xFF2E7D32)
        : score > 0.6
            ? const Color(0xFF66BB6A)
            : score > 0.3
                ? const Color(0xFFF59E0B)
                : const Color(0xFFEF4444);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 16, 12),
      child: Row(children: [
        IconButton(
          onPressed: widget.onClose,
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 18),
        ),
        const Expanded(
          child: TX('Soil Nutrients — 3D', style: TextStyle(
              color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
              color: color.withOpacity(0.18),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: color.withOpacity(0.6))),
          child: TX('$pct%', style: TextStyle(
              color: color, fontWeight: FontWeight.w900, fontSize: 14)),
        ),
      ]),
    );
  }
}

// ── A single bubble orbiting the block, bobbing gently up/down ───────────
class _OrbitBubble extends StatelessWidget {
  final double angle;
  final double bob;
  final _NutrientInfo info;
  final VoidCallback onTap;
  const _OrbitBubble({
    required this.angle,
    required this.bob,
    required this.info,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final cx = constraints.maxWidth / 2;
      final cy = constraints.maxHeight * 0.42;
      final rx = constraints.maxWidth * 0.40;
      final ry = constraints.maxHeight * 0.30;
      final dx = cx + rx * cos(angle) - 34;
      final dy = cy + ry * sin(angle) * 0.55 - 34 + bob;
      return Positioned(
        left: dx, top: dy,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 68, height: 68,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [
                info.tierColor.withOpacity(0.95),
                info.tierColor.withOpacity(0.65),
              ]),
              boxShadow: [
                BoxShadow(color: info.tierColor.withOpacity(0.55), blurRadius: 16, spreadRadius: 1),
              ],
              border: Border.all(color: Colors.white.withOpacity(0.5), width: 1.5),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              TX(info.emoji, style: const TextStyle(fontSize: 18)),
              TX(info.key, style: const TextStyle(
                  color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900)),
            ]),
          ),
        ),
      );
    });
  }
}

// ── The rotatable 3D extrusion of the real field polygon ──────────────────
class _Soil3DPainter extends CustomPainter {
  final List<Offset> footprint; // local XY, metres-ish, centred at origin
  final double yaw, pitch, score;
  const _Soil3DPainter({
    required this.footprint,
    required this.yaw,
    required this.pitch,
    required this.score,
  });

  static const _depth = 55.0;

  _Vec3 _rotate(_Vec3 p) {
    // Yaw (around vertical Y axis) — the free 360° spin.
    final cy = cos(yaw), sy = sin(yaw);
    final x1 = p.x * cy + p.z * sy;
    final z1 = -p.x * sy + p.z * cy;
    // Pitch (around X axis) — clamped tilt so we always see a 3/4 view.
    final cx = cos(pitch), sx = sin(pitch);
    final y2 = p.y * cx - z1 * sx;
    final z2 = p.y * sx + z1 * cx;
    return _Vec3(x1, y2, z2);
  }

  Offset _project(_Vec3 p, Offset center) {
    const focal = 420.0;
    final scale = focal / (focal + p.z);
    return Offset(center.dx + p.x * scale, center.dy + p.y * scale);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.46);
    final n = footprint.length;
    final top = footprint.map((p) => _Vec3(p.dx, 0, p.dy)).toList();
    final bottom = footprint.map((p) => _Vec3(p.dx, _depth, p.dy)).toList();

    final topR = top.map(_rotate).toList();
    final bottomR = bottom.map(_rotate).toList();
    final topP = topR.map((p) => _project(p, center)).toList();
    final bottomP = bottomR.map((p) => _project(p, center)).toList();

    // Side faces — one quad per polygon edge, painter's-algorithm sorted
    // by average rotated Z (larger z == further from camera == drawn first)
    // so nearer walls correctly cover the farther ones.
    final faces = <MapEntry<double, int>>[];
    for (int i = 0; i < n; i++) {
      final j = (i + 1) % n;
      final avgZ = (topR[i].z + topR[j].z + bottomR[i].z + bottomR[j].z) / 4;
      faces.add(MapEntry(avgZ, i));
    }
    faces.sort((a, b) => b.key.compareTo(a.key));

    final soilLight = const Color(0xFF8D6E63);
    final soilDark = const Color(0xFF4E342E);
    for (final f in faces) {
      final i = f.value;
      final j = (i + 1) % n;
      // Crude "facing the light" shading: brighter when the wall's screen
      // projection is wider (roughly facing the viewer at this yaw).
      final widthOnScreen = (topP[j].dx - topP[i].dx).abs();
      final shade = (widthOnScreen / 90).clamp(0.15, 1.0);
      final wallPaint = Paint()
        ..color = Color.lerp(soilDark, soilLight, shade)!;
      final path = Path()
        ..moveTo(topP[i].dx, topP[i].dy)
        ..lineTo(topP[j].dx, topP[j].dy)
        ..lineTo(bottomP[j].dx, bottomP[j].dy)
        ..lineTo(bottomP[i].dx, bottomP[i].dy)
        ..close();
      canvas.drawPath(path, wallPaint);
    }

    // Top face — the "soil surface", coloured green→red by overall score,
    // drawn last so it always sits above every wall.
    final healthColor = score > 0.8
        ? const Color(0xFF66BB6A)
        : score > 0.6
            ? const Color(0xFF9CCC65)
            : score > 0.3
                ? const Color(0xFFF6C453)
                : const Color(0xFFE57373);
    final topPath = Path()..moveTo(topP[0].dx, topP[0].dy);
    for (int i = 1; i < n; i++) {
      topPath.lineTo(topP[i].dx, topP[i].dy);
    }
    topPath.close();
    canvas.drawPath(topPath, Paint()
      ..shader = LinearGradient(
        colors: [healthColor, healthColor.withOpacity(0.75)],
        begin: Alignment.topLeft, end: Alignment.bottomRight,
      ).createShader(topPath.getBounds()));
    canvas.drawPath(topPath, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.white.withOpacity(0.35));
  }

  @override
  bool shouldRepaint(_Soil3DPainter old) =>
      old.yaw != yaw || old.pitch != pitch || old.score != score ||
      old.footprint != footprint;
}

// ── Detail sheet shown when a bubble is tapped ─────────────────────────────
class _NutrientDetailSheet extends StatelessWidget {
  final _NutrientInfo info;
  const _NutrientDetailSheet({required this.info});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + MediaQuery.of(context).padding.bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Center(child: Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
        const SizedBox(height: 18),
        Row(children: [
          Container(
            width: 52, height: 52,
            decoration: BoxDecoration(shape: BoxShape.circle, color: info.tierColor.withOpacity(0.15)),
            child: Center(child: TX(info.emoji, style: const TextStyle(fontSize: 24))),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX(info.label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            TX('${info.value.toStringAsFixed(info.unit == '' ? 2 : 1)} ${info.unit}',
                style: TextStyle(fontSize: 14, color: Colors.grey.shade600, fontWeight: FontWeight.w600)),
          ])),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: info.tierColor.withOpacity(0.15),
                borderRadius: BorderRadius.circular(12)),
            child: TX(info.tier, style: TextStyle(color: info.tierColor, fontWeight: FontWeight.w800, fontSize: 13)),
          ),
        ]),
        const SizedBox(height: 18),
        if (info.trend.length >= 2) ...[
          const TX('3-MONTH TREND', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
              color: Colors.black45, letterSpacing: 1.2)),
          const SizedBox(height: 8),
          SizedBox(height: 90, child: CustomPaint(
            painter: _SparklinePainter(values: info.trend, color: info.tierColor),
            child: Container(),
          )),
          if (info.trendDates.length == info.trend.length) ...[
            const SizedBox(height: 4),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              TX(info.trendDates.first, style: const TextStyle(fontSize: 11, color: Colors.black38)),
              TX(info.trendDates.last, style: const TextStyle(fontSize: 11, color: Colors.black38)),
            ]),
          ],
          const SizedBox(height: 18),
        ],
        const TX('WHAT THIS MEANS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
            color: Colors.black45, letterSpacing: 1.2)),
        const SizedBox(height: 6),
        TX(info.requirementNote, style: const TextStyle(fontSize: 14, height: 1.4, color: Colors.black87)),
      ]),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  final List<double> values;
  final Color color;
  const _SparklinePainter({required this.values, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final minV = values.reduce(min);
    final maxV = values.reduce(max);
    final range = (maxV - minV).abs() < 0.001 ? 1.0 : (maxV - minV);
    final path = Path();
    final fillPath = Path();
    for (int i = 0; i < values.length; i++) {
      final x = values.length == 1 ? size.width / 2 : size.width * i / (values.length - 1);
      final t = (values[i] - minV) / range;
      final y = size.height - t * size.height * 0.85 - size.height * 0.05;
      if (i == 0) {
        path.moveTo(x, y);
        fillPath.moveTo(x, size.height);
        fillPath.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
      canvas.drawCircle(Offset(x, y), 3.5, Paint()..color = color);
    }
    fillPath.lineTo(size.width, size.height);
    fillPath.close();
    canvas.drawPath(fillPath, Paint()..color = color.withOpacity(0.12));
    canvas.drawPath(path, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..color = color);
  }

  @override
  bool shouldRepaint(_SparklinePainter old) => old.values != values || old.color != color;
}
