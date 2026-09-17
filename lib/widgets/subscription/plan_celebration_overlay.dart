import 'dart:math';
import 'package:flutter/material.dart';
import '../../constants/app_constants.dart' show AppColors;
import '../../services/subscription_service.dart';
import '../tx.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  PLAN CELEBRATION OVERLAY
//
//  Shown right after a successful payment verify — a burst of falling
//  confetti (hand-painted, no new package dependency) plus a "Welcome to
//  {Plan}!" card in that plan's own pastel theme, nudging the farmer to
//  go explore what just unlocked.
// ═══════════════════════════════════════════════════════════════════════════

class PlanCelebrationOverlay extends StatefulWidget {
  final String planCode;
  final String planName;
  final List<String> unlockedFeatures;
  final VoidCallback onDismiss;

  const PlanCelebrationOverlay({
    super.key,
    required this.planCode,
    required this.planName,
    required this.unlockedFeatures,
    required this.onDismiss,
  });

  @override
  State<PlanCelebrationOverlay> createState() => _PlanCelebrationOverlayState();
}

class _PlanCelebrationOverlayState extends State<PlanCelebrationOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final List<_ConfettiPiece> _pieces;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(seconds: 4))..forward();
    final rng = Random(widget.planCode.hashCode);
    const confettiColors = [
      Color(0xFFFFB74D), Color(0xFF4FC3F7), Color(0xFFAED581),
      Color(0xFFBA68C8), Color(0xFFFF8A65), Color(0xFFFFF176),
      Color(0xFF4DB6AC), Color(0xFFF06292),
    ];
    _pieces = List.generate(70, (i) {
      return _ConfettiPiece(
        x: rng.nextDouble(),
        delay: rng.nextDouble() * 0.35,
        fallSpeed: 0.7 + rng.nextDouble() * 0.6,
        drift: (rng.nextDouble() - 0.5) * 0.35,
        size: 6 + rng.nextDouble() * 7,
        color: confettiColors[i % confettiColors.length],
        shape: i % 3,
        spinSpeed: (rng.nextDouble() - 0.5) * 8,
      );
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = themeForPlan(widget.planCode);
    return Positioned.fill(
      child: Material(
        color: Colors.black.withOpacity(0.45),
        child: Stack(children: [
          // ── Falling confetti layer — sits behind the card, ignores taps ──
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _ctrl,
                builder: (context, _) => CustomPaint(
                  painter: _ConfettiPainter(pieces: _pieces, t: _ctrl.value),
                ),
              ),
            ),
          ),

          // ── Celebration card ────────────────────────────────────────
          Center(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 32),
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.white, theme.pastel],
                  begin: Alignment.topCenter, end: Alignment.bottomCenter,
                ),
                borderRadius: BorderRadius.circular(28),
                boxShadow: [BoxShadow(color: theme.base.withOpacity(0.35), blurRadius: 30, offset: const Offset(0, 12))],
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.4, end: 1.0),
                  duration: const Duration(milliseconds: 550),
                  curve: Curves.elasticOut,
                  builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                  child: Container(
                    width: 76, height: 76,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [theme.base, theme.deep],
                          begin: Alignment.topLeft, end: Alignment.bottomRight),
                      shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: theme.base.withOpacity(0.5), blurRadius: 18)],
                    ),
                    alignment: Alignment.center,
                    child: const TX('🎉', style: TextStyle(fontSize: 36)),
                  ),
                ),
                const SizedBox(height: 18),
                TX('Congratulations!',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: theme.deep)),
                const SizedBox(height: 6),
                TX('Welcome to ${widget.planName} 🌱',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textDark)),
                const SizedBox(height: 14),
                if (widget.unlockedFeatures.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.6), borderRadius: BorderRadius.circular(14)),
                    child: Column(children: [
                      TX('You just unlocked', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: theme.deep)),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 6, runSpacing: 6,
                        children: widget.unlockedFeatures.take(8).map((f) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                          decoration: BoxDecoration(color: theme.base.withOpacity(0.16), borderRadius: BorderRadius.circular(10)),
                          child: TX('${featureEmoji(f)} ${featureLabel(f)}',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: theme.deep)),
                        )).toList(),
                      ),
                    ]),
                  ),
                const SizedBox(height: 18),
                TX('Go explore what\'s new — every screen you visit now shows a bit more.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600, height: 1.4)),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.base,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: widget.onDismiss,
                    child: const TX('Start Exploring', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _ConfettiPiece {
  final double x;         // 0-1 horizontal start position
  final double delay;     // 0-1 fraction of the animation before it starts falling
  final double fallSpeed; // relative fall speed multiplier
  final double drift;     // horizontal sway amount
  final double size;
  final Color color;
  final int shape;        // 0=rect, 1=circle, 2=triangle
  final double spinSpeed;
  const _ConfettiPiece({
    required this.x, required this.delay, required this.fallSpeed, required this.drift,
    required this.size, required this.color, required this.shape, required this.spinSpeed,
  });
}

class _ConfettiPainter extends CustomPainter {
  final List<_ConfettiPiece> pieces;
  final double t; // 0..1 overall animation progress
  _ConfettiPainter({required this.pieces, required this.t});

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in pieces) {
      final localT = ((t - p.delay) / (1 - p.delay)).clamp(0.0, 1.0);
      if (localT <= 0) continue;
      final fallY = localT * p.fallSpeed;
      if (fallY > 1.15) continue; // already off the bottom of the screen
      final dx = p.x * size.width + sin(localT * pi * 4) * p.drift * size.width;
      final dy = fallY * (size.height + 40) - 20;
      final angle = localT * p.spinSpeed * pi;
      final opacity = localT > 0.85 ? (1 - localT) / 0.15 : 1.0;

      canvas.save();
      canvas.translate(dx, dy);
      canvas.rotate(angle);
      final paint = Paint()..color = p.color.withOpacity(opacity.clamp(0.0, 1.0));
      switch (p.shape) {
        case 0:
          canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: p.size, height: p.size * 0.5), paint);
          break;
        case 1:
          canvas.drawCircle(Offset.zero, p.size * 0.4, paint);
          break;
        default:
          final path = Path()
            ..moveTo(0, -p.size * 0.5)
            ..lineTo(p.size * 0.45, p.size * 0.35)
            ..lineTo(-p.size * 0.45, p.size * 0.35)
            ..close();
          canvas.drawPath(path, paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiPainter old) => old.t != t;
}
