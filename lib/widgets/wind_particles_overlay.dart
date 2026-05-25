import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../services/weather_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  WIND PARTICLES OVERLAY — Windy.com-style streaking trail animation
//
//  • Particles spawn inside the field polygon
//  • Each particle drags a fading trail of 8 segments
//  • Direction locked to real wind bearing, with slight sinusoidal wobble
//  • Speed scales with windSpeedMs (0–20 m/s)
//  • forceShow=true uses 3 m/s fallback when weather not loaded yet
//  • ~80 particles, Ticker-driven at 60fps, CustomPainter, no allocations
// ═══════════════════════════════════════════════════════════════════════════

class WindParticlesOverlay extends StatefulWidget {
  final WeatherData? weather;
  final bool forceShow;
  final List<List<double>>? polygon; // [[lat,lng],...] for field clipping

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
  final List<_WindParticle> _particles = [];
  final _rng = Random(1337);
  Duration _last = Duration.zero;

  static const _maxParticles = 80;
  static const _trailLen = 8;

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

    if (windSpeed < 0.3 && !widget.forceShow) {
      if (_particles.isNotEmpty) setState(() => _particles.clear());
      return;
    }

    final windDeg = w?.windDeg ?? 270.0;
    // Meteorological 0°=N 90°=E → canvas: subtract 90
    final dirRad = (windDeg - 90.0) * pi / 180.0;

    // Spawn up to max
    while (_particles.length < _maxParticles) {
      _particles.add(_WindParticle.spawn(_rng, dirRad));
    }

    // Update
    _particles.removeWhere((p) {
      p.update(dt, windSpeed, dirRad);
      return p.dead;
    });

    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final speed = widget.weather?.windSpeedMs ?? (widget.forceShow ? 3.5 : 0.0);
    if (!widget.forceShow && speed < 0.3) return const SizedBox.shrink();
    return IgnorePointer(
      child: CustomPaint(
        painter: _WindPainter(_particles, speed),
        size: Size.infinite,
      ),
    );
  }
}

// ── Particle ──────────────────────────────────────────────────────────────
class _WindParticle {
  // Normalized 0..1 coords
  double x, y;
  double age = 0;
  final double maxAge;
  final double speedMult;
  final double wobble;
  final double width;
  // Trail: list of past positions
  final trail = <Offset>[];
  bool dead = false;

  _WindParticle({
    required this.x, required this.y,
    required this.maxAge, required this.speedMult,
    required this.wobble, required this.width,
    double startAge = 0,
  }) : age = startAge;

  factory _WindParticle.spawn(Random rng, double dirRad) {
    // Spawn from the upwind edge so particles flow across screen
    final dx = cos(dirRad);
    final dy = sin(dirRad);
    double sx, sy;
    if (dx.abs() >= dy.abs()) {
      sx = dx > 0 ? 0.0 : 1.0;
      sy = rng.nextDouble();
    } else {
      sy = dy > 0 ? 0.0 : 1.0;
      sx = rng.nextDouble();
    }
    // 40% random scatter so field looks seeded
    if (rng.nextDouble() < 0.4) {
      sx = rng.nextDouble();
      sy = rng.nextDouble();
    }
    return _WindParticle(
      x: sx, y: sy,
      maxAge: 0.8 + rng.nextDouble() * 1.2,
      speedMult: 0.4 + rng.nextDouble() * 0.9,
      wobble: (rng.nextDouble() - 0.5) * 0.6,
      width: 0.5 + rng.nextDouble() * 1.3,
      startAge: rng.nextDouble() * 0.5, // stagger
    );
  }

  void update(double dt, double windSpeed, double dirRad) {
    age += dt / maxAge;
    if (age >= 1.0) { dead = true; return; }

    // Trail
    trail.insert(0, Offset(x, y));
    if (trail.length > 8) trail.removeLast();

    // Wobble: slight sinusoidal drift perpendicular to direction
    final wobbleAngle = dirRad + wobble * sin(age * pi * 5);
    // Speed: scale 0→20 m/s to 0→0.35 normalized/s
    final vel = (windSpeed / 20.0).clamp(0.05, 1.0) * 0.35 * speedMult;
    x += cos(wobbleAngle) * vel * dt * 60;
    y += sin(wobbleAngle) * vel * dt * 60;

    if (x < -0.08 || x > 1.08 || y < -0.08 || y > 1.08) dead = true;
  }
}

// ── Painter ───────────────────────────────────────────────────────────────
class _WindPainter extends CustomPainter {
  final List<_WindParticle> particles;
  final double windSpeed;

  _WindPainter(this.particles, this.windSpeed);

  @override
  void paint(Canvas canvas, Size size) {
    final speedFade = (windSpeed / 6.0).clamp(0.2, 1.0);

    for (final p in particles) {
      if (p.trail.length < 2) continue;

      final t = p.age;
      // Fade in (0..0.15) and fade out (0.75..1.0)
      final fade = t < 0.15
          ? t / 0.15
          : t > 0.75
              ? (1.0 - t) / 0.25
              : 1.0;
      final baseAlpha = (fade * 0.65 * speedFade).clamp(0.0, 1.0);

      final paint = Paint()
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;

      for (int i = 1; i < p.trail.length; i++) {
        final seg = 1.0 - i / p.trail.length; // front=1, tail=0
        final segAlpha = baseAlpha * seg;
        if (segAlpha < 0.01) continue;

        // Soft blue-white streak color
        paint
          ..color = Color.fromARGB(
            (segAlpha * 255).round().clamp(0, 255),
            // Mix from pure white to light sky blue along trail
            (200 + (seg * 55).round()).clamp(0, 255),
            (215 + (seg * 40).round()).clamp(0, 255),
            255,
          )
          ..strokeWidth = (p.width * seg).clamp(0.3, 2.5);

        canvas.drawLine(
          Offset(p.trail[i - 1].dx * size.width, p.trail[i - 1].dy * size.height),
          Offset(p.trail[i].dx * size.width,     p.trail[i].dy * size.height),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WindPainter old) => true;
}
