import 'dart:math';
import 'package:flutter/material.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  FARM ANIMATION WIDGET
//  Draws a farm scene with a red tractor that drives when isTyping = true
//  and stops when isTyping = false.
// ═══════════════════════════════════════════════════════════════════════════

class FarmAnimationWidget extends StatefulWidget {
  /// Notifier — set to true when any text field is active / being typed in.
  final ValueNotifier<bool> isTypingNotifier;
  final double height;

  const FarmAnimationWidget({
    super.key,
    required this.isTypingNotifier,
    this.height = 260,
  });

  @override
  State<FarmAnimationWidget> createState() => _FarmAnimationWidgetState();
}

class _FarmAnimationWidgetState extends State<FarmAnimationWidget>
    with TickerProviderStateMixin {

  // Tractor drive animation (0→1, repeating)
  late AnimationController _tractorCtrl;
  // Cloud drift (slow, always running)
  late AnimationController _cloudCtrl;
  // Smoke puff opacity when moving
  late AnimationController _smokeCtrl;
  // Wheel spin
  late AnimationController _wheelCtrl;

  @override
  void initState() {
    super.initState();

    _tractorCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    );

    _cloudCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 30),
    )..repeat();

    _smokeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat(reverse: true);

    _wheelCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );

    widget.isTypingNotifier.addListener(_onTypingChanged);
  }

  void _onTypingChanged() {
    if (widget.isTypingNotifier.value) {
      _tractorCtrl.repeat();
      _wheelCtrl.repeat();
    } else {
      _tractorCtrl.stop();
      _wheelCtrl.stop();
    }
  }

  @override
  void dispose() {
    widget.isTypingNotifier.removeListener(_onTypingChanged);
    _tractorCtrl.dispose();
    _cloudCtrl.dispose();
    _smokeCtrl.dispose();
    _wheelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: widget.height,
      child: AnimatedBuilder(
        animation: Listenable.merge(
            [_tractorCtrl, _cloudCtrl, _smokeCtrl, _wheelCtrl]),
        builder: (_, __) => CustomPaint(
          painter: _FarmScenePainter(
            tractorProgress: _tractorCtrl.value,
            cloudProgress:   _cloudCtrl.value,
            smokeProgress:   _smokeCtrl.value,
            wheelAngle:      _wheelCtrl.value * 2 * pi,
            isMoving:        widget.isTypingNotifier.value,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
class _FarmScenePainter extends CustomPainter {
  final double tractorProgress; // 0→1 repeating
  final double cloudProgress;   // 0→1 repeating
  final double smokeProgress;   // 0→1 repeating (pulse)
  final double wheelAngle;      // radians
  final bool   isMoving;

  const _FarmScenePainter({
    required this.tractorProgress,
    required this.cloudProgress,
    required this.smokeProgress,
    required this.wheelAngle,
    required this.isMoving,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    _drawSky(canvas, size);
    _drawSun(canvas, size);
    _drawClouds(canvas, size);
    _drawHills(canvas, size);
    _drawWheat(canvas, size);
    _drawTractor(canvas, size);
    _drawFence(canvas, size);
    _drawFlowers(canvas, size);
  }

  // ── Sky gradient ────────────────────────────────────────────────────
  void _drawSky(Canvas canvas, Size size) {
    final paint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF87CEEB), // sky blue
          Color(0xFFB8E8F5), // light cyan
          Color(0xFFD4F5C4), // pale green horizon
        ],
        stops: [0.0, 0.6, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width, size.height), paint);
  }

  // ── Sun ──────────────────────────────────────────────────────────────
  void _drawSun(Canvas canvas, Size size) {
    final w = size.width;
    final cx = w * 0.82;
    final cy = size.height * 0.18;

    // Glow
    canvas.drawCircle(
      Offset(cx, cy),
      38,
      Paint()
        ..color = const Color(0xFFFFF176).withOpacity(0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );
    // Main sun
    canvas.drawCircle(
      Offset(cx, cy),
      26,
      Paint()..color = const Color(0xFFFDD835),
    );
    // Inner highlight
    canvas.drawCircle(
      Offset(cx - 6, cy - 6),
      8,
      Paint()..color = const Color(0xFFFFF9C4).withOpacity(0.7),
    );
  }

  // ── Clouds ───────────────────────────────────────────────────────────
  void _drawClouds(Canvas canvas, Size size) {
    final w = size.width;
    // Cloud 1 — slow drift right
    final c1x = (w * 0.15 + cloudProgress * w * 0.3) % (w + 100) - 50;
    _drawCloud(canvas, c1x, size.height * 0.12, 1.0);

    // Cloud 2 — medium drift
    final c2x = (w * 0.55 + cloudProgress * w * 0.18) % (w + 80) - 40;
    _drawCloud(canvas, c2x, size.height * 0.08, 0.65);

    // Cloud 3 — slightly faster
    final c3x = (w * 0.35 + cloudProgress * w * 0.24) % (w + 60) - 30;
    _drawCloud(canvas, c3x, size.height * 0.20, 0.50);
  }

  void _drawCloud(Canvas canvas, double cx, double cy, double scale) {
    final p = Paint()..color = Colors.white.withOpacity(0.9);
    for (final (dx, dy, r) in [
      (0.0, 0.0, 20.0 * scale),
      (-18.0 * scale, 6.0 * scale, 15.0 * scale),
      (18.0 * scale, 6.0 * scale, 15.0 * scale),
      (-8.0 * scale, -5.0 * scale, 17.0 * scale),
      (10.0 * scale, -4.0 * scale, 14.0 * scale),
    ]) {
      canvas.drawCircle(Offset(cx + dx, cy + dy), r, p);
    }
  }

  // ── Rolling hills ────────────────────────────────────────────────────
  void _drawHills(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Back hill — dark green
    final backPath = Path()
      ..moveTo(0, h * 0.52)
      ..quadraticBezierTo(w * 0.25, h * 0.25, w * 0.55, h * 0.42)
      ..quadraticBezierTo(w * 0.75, h * 0.55, w, h * 0.40)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(backPath,
        Paint()..color = const Color(0xFF5D9E3F));

    // Back hill shadow overlay
    final backShade = Path()
      ..moveTo(w * 0.55, h * 0.42)
      ..quadraticBezierTo(w * 0.70, h * 0.50, w, h * 0.38)
      ..lineTo(w, h)
      ..lineTo(w * 0.55, h)
      ..close();
    canvas.drawPath(backShade,
        Paint()..color = const Color(0xFF7AB648).withOpacity(0.5));

    // Mid hill — bright green (the main hill with tractor)
    final midPath = Path()
      ..moveTo(0, h * 0.65)
      ..quadraticBezierTo(w * 0.15, h * 0.38, w * 0.45, h * 0.50)
      ..quadraticBezierTo(w * 0.65, h * 0.60, w, h * 0.50)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(midPath,
        Paint()..color = const Color(0xFF7DC94E));

    // Mid hill highlights (lighter stripes — crop rows)
    for (var i = 0; i < 12; i++) {
      final t    = i / 12.0;
      final hx   = w * t;
      // Y on the mid hill bezier (approximation)
      final hy   = _hillY(t, h);
      final rowP = Paint()
        ..color = const Color(0xFF8FD960).withOpacity(0.35)
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke;
      canvas.drawLine(
          Offset(hx, hy - 2),
          Offset(hx, hy + 28),
          rowP);
    }

    // Near ground — dark green strip
    final groundPath = Path()
      ..moveTo(0, h * 0.80)
      ..lineTo(w, h * 0.78)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(groundPath,
        Paint()..color = const Color(0xFF4A8A2A));

    // Ground highlight
    canvas.drawPath(
      Path()
        ..moveTo(0, h * 0.80)
        ..lineTo(w, h * 0.78)
        ..lineTo(w, h * 0.82)
        ..lineTo(0, h * 0.84)
        ..close(),
      Paint()..color = const Color(0xFF5BA030).withOpacity(0.6),
    );
  }

  // Y position on the mid hill at horizontal fraction t
  double _hillY(double t, double h) {
    // Approximate the quadraticBezierTo from (0, h*0.65) → (w*0.45, h*0.5) → (w, h*0.5)
    if (t < 0.45) {
      final s = t / 0.45;
      return h * (0.65 * (1-s)*(1-s) + 0.38 * 2*(1-s)*s + 0.50 * s*s);
    } else {
      final s = (t - 0.45) / 0.55;
      return h * (0.50 * (1-s)*(1-s) + 0.60 * 2*(1-s)*s + 0.50 * s*s);
    }
  }

  // ── Wheat stalks on the hill ─────────────────────────────────────────
  void _drawWheat(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final stalkP = Paint()
      ..color = const Color(0xFFD4A820)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    final headP = Paint()
      ..color = const Color(0xFFE8C040)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    final rng = Random(42);
    for (var i = 0; i < 22; i++) {
      final t    = 0.08 + rng.nextDouble() * 0.84;
      final x    = w * t;
      final base = _hillY(t, h) + 28;
      if (base > h * 0.78) continue;
      final ht = 14.0 + rng.nextDouble() * 8;
      canvas.drawLine(Offset(x, base), Offset(x, base - ht), stalkP);
      // Head
      canvas.drawArc(
          Rect.fromCenter(center: Offset(x, base - ht), width: 7, height: 10),
          -pi / 2, pi,
          false, headP);
    }
  }

  // ── Red tractor ───────────────────────────────────────────────────────
  void _drawTractor(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Tractor horizontal position: oscillates from 8% to 65% of width
    // using a smooth back-and-forth (triangle wave)
    final t = tractorProgress;
    final wave = t < 0.5 ? t * 2 : 2 - t * 2; // 0→1→0
    final tx = w * 0.08 + wave * w * 0.52;

    // Y on the hill
    final hillFrac = (tx - w * 0.08) / (w * 0.85);
    final ty = _hillY(hillFrac.clamp(0.0, 1.0), h) + 18;

    // Tilt angle based on slope direction
    double slope = 0;
    if (tractorProgress > 0.0) {
      final tilt = t < 0.5 ? -0.12 : 0.12; // going up = tilt forward
      slope = tilt;
    }

    canvas.save();
    canvas.translate(tx, ty);
    canvas.rotate(slope);

    _drawTractorShape(canvas);

    canvas.restore();

    // Smoke puffs above exhaust (only when moving)
    if (isMoving) {
      final exhaustX = tx - 22.0;
      final exhaustY = ty - 38.0;
      for (var i = 0; i < 3; i++) {
        final phase = (smokeProgress + i * 0.33) % 1.0;
        final alpha = (1 - phase) * 0.55;
        final radius = 4.0 + phase * 7.0;
        final offsetY = -phase * 18.0;
        canvas.drawCircle(
          Offset(exhaustX - phase * 5, exhaustY + offsetY),
          radius,
          Paint()..color = const Color(0xFF9E9E9E).withOpacity(alpha),
        );
      }
    }
  }

  void _drawTractorShape(Canvas canvas) {
    // ── Rear large wheel ────────────────────────────────────────────────
    final rearWheelPaint = Paint()..color = const Color(0xFF1A1A1A);
    canvas.drawCircle(const Offset(8, 14), 18, rearWheelPaint);
    // Tread lines
    final treadP = Paint()
      ..color = Colors.white.withOpacity(0.25)
      ..strokeWidth = 1.5;
    for (var i = 0; i < 8; i++) {
      final a = wheelAngle + i * pi / 4;
      canvas.drawLine(
        Offset(8 + cos(a) * 10, 14 + sin(a) * 10),
        Offset(8 + cos(a) * 16, 14 + sin(a) * 16),
        treadP,
      );
    }
    // Hub
    canvas.drawCircle(const Offset(8, 14), 5,
        Paint()..color = const Color(0xFFBDBDBD));
    canvas.drawCircle(const Offset(8, 14), 3,
        Paint()..color = const Color(0xFF616161));

    // ── Body (main red rectangle) ────────────────────────────────────────
    final bodyP = Paint()..color = const Color(0xFFD32F2F);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(-30, -14, 48, 22), const Radius.circular(4)),
      bodyP,
    );
    // Body shadow
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(-30, 2, 48, 6), const Radius.circular(3)),
      Paint()..color = const Color(0xFFB71C1C).withOpacity(0.5),
    );

    // ── Hood (raised front) ───────────────────────────────────────────────
    final hoodPath = Path()
      ..moveTo(-30, -14)
      ..lineTo(-30, -24)
      ..lineTo(-10, -28)
      ..lineTo(8, -18)
      ..lineTo(8, -14)
      ..close();
    canvas.drawPath(hoodPath, Paint()..color = const Color(0xFFBF360C));

    // ── Cab / roof ────────────────────────────────────────────────────────
    final cabP = Paint()..color = const Color(0xFF2E7D32);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(-22, -30, 26, 18), const Radius.circular(4)),
      cabP,
    );
    // Cab window
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(-18, -28, 14, 12), const Radius.circular(3)),
      Paint()..color = const Color(0xFF80DEEA).withOpacity(0.75),
    );
    // Window glint
    canvas.drawLine(const Offset(-16, -26), const Offset(-12, -19),
        Paint()..color = Colors.white.withOpacity(0.5)..strokeWidth = 1.5);

    // ── Exhaust pipe ──────────────────────────────────────────────────────
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(-26, -44, 5, 18), const Radius.circular(2)),
      Paint()..color = const Color(0xFF424242),
    );

    // ── Farmer silhouette in cab ──────────────────────────────────────────
    // Head
    canvas.drawCircle(const Offset(-12, -34),
        5, Paint()..color = const Color(0xFFFFCC80));
    // Hat
    final hatP = Paint()..color = const Color(0xFFE65100);
    canvas.drawOval(
        const Rect.fromLTWH(-17, -41, 10, 5), hatP);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(-15, -41, 7, 4), const Radius.circular(1)),
      hatP,
    );

    // ── Front small wheel ─────────────────────────────────────────────────
    canvas.drawCircle(const Offset(-28, 16), 10,
        Paint()..color = const Color(0xFF1A1A1A));
    canvas.drawCircle(const Offset(-28, 16), 3,
        Paint()..color = const Color(0xFFBDBDBD));

    // ── Axle highlight ───────────────────────────────────────────────────
    canvas.drawLine(const Offset(-28, 8), const Offset(8, 8),
        Paint()..color = const Color(0xFF424242)..strokeWidth = 2);
  }

  // ── Fence ───────────────────────────────────────────────────────────
  void _drawFence(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final fy = h * 0.79;

    final postP = Paint()
      ..color = const Color(0xFF6D4C41)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final wireP = Paint()
      ..color = const Color(0xFF5D4037).withOpacity(0.7)
      ..strokeWidth = 1.0;

    // Posts
    const int posts = 9;
    for (var i = 0; i < posts; i++) {
      final x = w * i / (posts - 1);
      canvas.drawLine(Offset(x, fy - 14), Offset(x, fy + 8), postP);
      // Barb
      canvas.drawLine(Offset(x - 4, fy - 10), Offset(x + 4, fy - 10),
          Paint()..color = const Color(0xFF5D4037)..strokeWidth = 1.5);
    }

    // Wire lines
    for (final dy in [-10.0, -4.0]) {
      canvas.drawLine(Offset(0, fy + dy), Offset(w, fy + dy), wireP);
      // Slight sag
      canvas.drawLine(Offset(0, fy + dy), Offset(w * 0.5, fy + dy + 3.0),
          wireP);
      canvas.drawLine(Offset(w * 0.5, fy + dy + 3.0), Offset(w, fy + dy),
          wireP);
    }
  }

  // ── Flowers at the bottom ────────────────────────────────────────────
  void _drawFlowers(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rng = Random(7);

    for (var i = 0; i < 14; i++) {
      final x = w * 0.04 + rng.nextDouble() * w * 0.92;
      final y = h * 0.84 + rng.nextDouble() * h * 0.10;

      // Stem
      canvas.drawLine(Offset(x, y), Offset(x, y + 12),
          Paint()..color = const Color(0xFF4CAF50)..strokeWidth = 1.2);

      // Petals
      final petalP = Paint()..color = Colors.white;
      for (var p = 0; p < 5; p++) {
        final angle = p * 2 * pi / 5;
        canvas.drawCircle(
            Offset(x + cos(angle) * 3.5, y + sin(angle) * 3.5),
            2.5, petalP);
      }
      // Centre
      canvas.drawCircle(Offset(x, y), 2.0,
          Paint()..color = const Color(0xFFFDD835));
    }
  }

  @override
  bool shouldRepaint(_FarmScenePainter old) => true;
}
