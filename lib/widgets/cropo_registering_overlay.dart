import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../constants/app_constants.dart';
import 'tx.dart';

/// Full-screen processing overlay shown while farmer registration + first
/// plot are saved. Soft CropO green motion — orbit ring, growing sprout,
/// cycling status lines — instead of a bare spinner.
class CropORegisteringOverlay extends StatefulWidget {
  const CropORegisteringOverlay({super.key});

  @override
  State<CropORegisteringOverlay> createState() =>
      _CropORegisteringOverlayState();
}

class _CropORegisteringOverlayState extends State<CropORegisteringOverlay>
    with TickerProviderStateMixin {
  static const _steps = <(IconData, String)>[
    (Icons.person_add_alt_1_rounded, 'Registering you in CropO…'),
    (Icons.agriculture_rounded, 'Creating your farm profile…'),
    (Icons.map_rounded, 'Saving your first plot…'),
    (Icons.eco_rounded, 'Almost ready — preparing your farm…'),
  ];

  late final AnimationController _orbit;
  late final AnimationController _pulse;
  late final AnimationController _sprout;
  late final AnimationController _stepCtrl;
  late final Animation<double> _sproutScale;
  late final Animation<double> _sproutFade;

  int _step = 0;

  @override
  void initState() {
    super.initState();
    _orbit = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    )..repeat();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);
    _sprout = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _sproutScale = CurvedAnimation(parent: _sprout, curve: Curves.elasticOut);
    _sproutFade = CurvedAnimation(parent: _sprout, curve: Curves.easeOut);
    _sprout.forward();

    _stepCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..addStatusListener((s) {
        if (s == AnimationStatus.completed && mounted) {
          setState(() => _step = (_step + 1) % _steps.length);
          _stepCtrl
            ..reset()
            ..forward();
        }
      });
    _stepCtrl.forward();
  }

  @override
  void dispose() {
    _orbit.dispose();
    _pulse.dispose();
    _sprout.dispose();
    _stepCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final step = _steps[_step];
    return Positioned.fill(
      child: Material(
        color: Colors.black.withValues(alpha: 0.58),
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 32),
            padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(28),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.22),
                  blurRadius: 40,
                  offset: const Offset(0, 16),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 112,
                  height: 112,
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_orbit, _pulse, _sprout]),
                    builder: (context, _) {
                      final glow = 0.18 + (_pulse.value * 0.16);
                      return Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: 96 + (_pulse.value * 10),
                            height: 96 + (_pulse.value * 10),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppColors.primary.withValues(alpha: glow),
                            ),
                          ),
                          CustomPaint(
                            size: const Size(112, 112),
                            painter: _OrbitRingPainter(
                              progress: _orbit.value,
                              color: AppColors.primary,
                              accent: AppColors.accent,
                            ),
                          ),
                          FadeTransition(
                            opacity: _sproutFade,
                            child: ScaleTransition(
                              scale: _sproutScale,
                              child: Container(
                                width: 64,
                                height: 64,
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: AppColors.greenLight,
                                ),
                                child: const Icon(
                                  Icons.eco_rounded,
                                  size: 34,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 22),
                const Text(
                  'CropO',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    color: AppColors.primary,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Welcome to your farm',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.grey.shade500,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 22),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 380),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, anim) {
                    return FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.18),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    );
                  },
                  child: Column(
                    key: ValueKey(_step),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(step.$1, size: 22, color: AppColors.primary),
                      const SizedBox(height: 10),
                      TX(
                        step.$2,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textDark,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(_steps.length, (i) {
                    final active = i == _step;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 280),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: active ? 18 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: active
                            ? AppColors.primary
                            : AppColors.primary.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    );
                  }),
                ),
                const SizedBox(height: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: SizedBox(
                    height: 3,
                    width: 160,
                    child: LinearProgressIndicator(
                      backgroundColor:
                          AppColors.primary.withValues(alpha: 0.12),
                      color: AppColors.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'This can take a moment on a slow connection',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textLight,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OrbitRingPainter extends CustomPainter {
  _OrbitRingPainter({
    required this.progress,
    required this.color,
    required this.accent,
  });

  final double progress;
  final Color color;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.42;
    final track = Paint()
      ..color = color.withValues(alpha: 0.12)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5;
    canvas.drawCircle(c, r, track);

    final sweep = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 2,
        colors: [
          color.withValues(alpha: 0.0),
          color,
          accent,
          color.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.35, 0.55, 0.85],
        transform: GradientRotation(progress * math.pi * 2),
      ).createShader(Rect.fromCircle(center: c, radius: r))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, r, sweep);

    // Orbiting seed dots
    for (final t in [0.0, 0.33, 0.66]) {
      final a = (progress + t) * math.pi * 2;
      final p = Offset(c.dx + r * math.cos(a), c.dy + r * math.sin(a));
      canvas.drawCircle(
        p,
        t == 0 ? 4.2 : 2.8,
        Paint()..color = t == 0 ? accent : color.withValues(alpha: 0.85),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OrbitRingPainter old) =>
      old.progress != progress;
}
