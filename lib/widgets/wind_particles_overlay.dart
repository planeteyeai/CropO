import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../services/weather_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  WIND PARTICLES OVERLAY — flowing-breeze streamlines
//
//  • Each streak is ONE continuous smooth curve (no dotted segments) that
//    sweeps across the screen and hooks gently at its leading end.
//  • Direction follows the real wind bearing (windDeg) at the plot.
//  • Sweep speed scales with the real wind speed (windSpeedMs): a calm breeze
//    drifts slowly, a strong wind moves briskly.
//  • forceShow=true uses a 3.5 m/s fallback until weather loads.
//  • Few, low-opacity streaks — airy, not a downpour. Ticker-driven, 60fps.
// ═══════════════════════════════════════════════════════════════════════════

class WindParticlesOverlay extends StatefulWidget {
  final WeatherData? weather;
  final bool forceShow;
  final List<List<double>>? polygon; // kept for API compatibility

  const WindParticlesOverlay({
    super.key,
    required this.weather,
    this.forceShow = false,
    this.polygon,
  });

  @override
  State<WindParticlesOverlay> createState() => _WindParticlesOverlayState();
}

class _WindParticlesOverlayState extends State<WindParticlesOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final List<_WindStreak> _streaks = [];
  final _rng = Random(1337);
  Duration _last = Duration.zero;
  bool _filled = false;

  // ── Look & feel (tune to taste) ─────────────────────────────────────────
  static const int    _maxStreaks = 26;   // few, elegant — not rain
  static const double _curlAmount = 0.16; // how hard the leading end hooks
  static const double _dashLen    = 0.42; // visible length along each streamline
  static const double _spanLen    = 1.25; // how far a streamline reaches across

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    if (!mounted) return;
    final dt = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = elapsed;

    final w = widget.weather;
    final windSpeed = w?.windSpeedMs ?? (widget.forceShow ? 3.5 : 0.0);

    // No wind → clear (unless we're forcing a preview).
    if (windSpeed < 0.3 && !widget.forceShow) {
      if (_streaks.isNotEmpty) setState(() => _streaks.clear());
      return;
    }

    // Real wind speed (m/s) → how fast streamlines sweep across.
    //   ~2 m/s  (calm)   → slow drift
    //   ~20 m/s (storm)  → brisk movement
    final flow = 0.06 + (windSpeed / 20.0).clamp(0.0, 1.0) * 0.50;

    // First frame: prefill with staggered positions so nothing pops in.
    if (!_filled) {
      for (int i = 0; i < _maxStreaks; i++) {
        _streaks.add(_WindStreak.spawn(_rng, startHead: _rng.nextDouble() * 1.18));
      }
      _filled = true;
    }

    // Advance; recycle finished streaks from the upwind edge.
    _streaks.removeWhere((s) {
      s.update(dt, flow);
      return s.dead;
    });
    while (_streaks.length < _maxStreaks) {
      _streaks.add(_WindStreak.spawn(_rng, startHead: _rng.nextDouble() * 0.08));
    }

    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final speed = widget.weather?.windSpeedMs ?? (widget.forceShow ? 3.5 : 0.0);
    if (!widget.forceShow && speed < 0.3) return const SizedBox.shrink();

    // Meteorological bearing (0°=N, 90°=E) → canvas angle.
    final windDeg = widget.weather?.windDeg ?? 270.0;
    final dirRad  = (windDeg - 90.0) * pi / 180.0;

    return IgnorePointer(
      child: CustomPaint(
        painter: _WindPainter(
          streaks:    _streaks,
          dirRad:     dirRad,
          windSpeed:  speed,
          curlAmount: _curlAmount,
          dashLen:    _dashLen,
          spanLen:    _spanLen,
        ),
        size: Size.infinite,
      ),
    );
  }
}

// ── A single flowing streak ─────────────────────────────────────────────────
class _WindStreak {
  final double lane;        // perpendicular offset (which "lane" across the flow)
  final double amp;         // sway amplitude
  final double freq;        // sway frequency
  final double phase;       // sway phase
  final double curlDir;     // +1 / -1 — which way the leading end hooks
  final double width;       // stroke width
  final double baseAlpha;   // peak opacity
  final double speedJitter; // per-streak speed variation
  double head;              // leading position along the streamline (0..~1.18)
  bool dead = false;

  _WindStreak({
    required this.lane,
    required this.amp,
    required this.freq,
    required this.phase,
    required this.curlDir,
    required this.width,
    required this.baseAlpha,
    required this.speedJitter,
    required this.head,
  });

  factory _WindStreak.spawn(Random rng, {double startHead = 0}) {
    return _WindStreak(
      lane:        rng.nextDouble() * 1.6 - 0.8,
      amp:         0.02 + rng.nextDouble() * 0.08,
      freq:        0.8 + rng.nextDouble() * 0.9,
      phase:       rng.nextDouble() * pi * 2,
      curlDir:     rng.nextBool() ? 1.0 : -1.0,
      width:       0.9 + rng.nextDouble() * 1.7,
      baseAlpha:   0.18 + rng.nextDouble() * 0.30,
      speedJitter: 0.7 + rng.nextDouble() * 0.6,
      head:        startHead,
    );
  }

  void update(double dt, double flow) {
    head += dt * flow * speedJitter;
    if (head - 0.42 > 1.18) dead = true;
  }
}

// ── Painter — continuous smooth streamlines with an end-curl ─────────────────
class _WindPainter extends CustomPainter {
  final List<_WindStreak> streaks;
  final double dirRad;
  final double windSpeed;
  final double curlAmount;
  final double dashLen;
  final double spanLen;

  _WindPainter({
    required this.streaks,
    required this.dirRad,
    required this.windSpeed,
    required this.curlAmount,
    required this.dashLen,
    required this.spanLen,
  });

  // Point at parameter [s] (0..1) along a streak, in pixel space.
  Offset _point(double s, _WindStreak st, Size size) {
    final ux = cos(dirRad), uy = sin(dirRad); // flow direction
    final pxv = -uy, pyv = ux;                // perpendicular

    // Centre the streamline so it crosses the screen along the flow.
    double nx = (0.5 - ux * spanLen * 0.5) + ux * (s * spanLen);
    double ny = (0.5 - uy * spanLen * 0.5) + uy * (s * spanLen);

    // Lane offset + gentle sway perpendicular to the flow.
    double off = st.lane + st.amp * sin(s * pi * st.freq + st.phase);

    // The "little curve at the end": hook the leading 38% sideways.
    if (s > 0.62) {
      final t = (s - 0.62) / 0.38;
      final e = t * t * (3 - 2 * t); // smoothstep ease-in
      off += st.curlDir * curlAmount * e;
    }

    nx += pxv * off;
    ny += pyv * off;
    return Offset(nx * size.width, ny * size.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final speedFade = (windSpeed / 6.0).clamp(0.30, 1.0);
    const samples = 20;

    for (final st in streaks) {
      // Fade in as the streak enters, fade out as it leaves.
      final h = st.head;
      double edge;
      if (h < 0.18) {
        edge = h / 0.18;
      } else if (h > 0.95) {
        edge = (1.18 - h) / 0.23;
      } else {
        edge = 1.0;
      }
      edge = edge.clamp(0.0, 1.0);

      final alpha = (st.baseAlpha * edge * speedFade).clamp(0.0, 1.0);
      if (alpha < 0.02) continue;

      // Sample the visible arc [tail .. head] clipped to [0,1] — contiguous,
      // so the path stays a single unbroken line (no dotting).
      final tail = st.head - dashLen;
      final pts = <Offset>[];
      for (int i = 0; i <= samples; i++) {
        final s = tail + (i / samples) * dashLen;
        if (s < 0.0 || s > 1.0) continue;
        pts.add(_point(s, st, size));
      }
      if (pts.length < 3) continue;

      // One smooth path through the points (quadratic via midpoints).
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (int i = 1; i < pts.length - 1; i++) {
        final mid = Offset(
          (pts[i].dx + pts[i + 1].dx) / 2,
          (pts[i].dy + pts[i + 1].dy) / 2,
        );
        path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
      }
      path.lineTo(pts.last.dx, pts.last.dy);

      // Soft taper via a gradient along the streak: transparent tail →
      // bright white body → pale-cyan curled head fading out.
      final rect = Rect.fromPoints(pts.first, pts.last);
      final safe = rect.isEmpty
          ? Rect.fromCenter(center: pts.first, width: 1, height: 1)
          : rect;

      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            colors: [
              Colors.white.withOpacity(0.0),
              Colors.white.withOpacity(alpha),
              Colors.white.withOpacity(alpha * 0.85),
              const Color(0xFFB3E5FC).withOpacity(alpha * 0.6),
              const Color(0xFFB3E5FC).withOpacity(0.0),
            ],
            stops: const [0.0, 0.28, 0.62, 0.86, 1.0],
          ).createShader(safe)
          ..strokeWidth = st.width.clamp(0.9, 2.8)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke
          ..isAntiAlias = true,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WindPainter old) => true;
}
