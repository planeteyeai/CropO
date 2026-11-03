import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'tx.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  FARM BUBBLE POPUP — Comic-style speech bubble notification widget
//
//  Each popup:
//    • Springs from the exact UI element that triggered it
//    • Has an icon + type label + title + message + CTA button
//    • Auto-dismisses with an animated progress bar
//    • Particle burst on appear, glow pulse, gentle hover float
//    • Tail points toward the source component
// ═══════════════════════════════════════════════════════════════════════════

// ─── Source enum ─────────────────────────────────────────────────────────────
/// Which UI element the bubble tail points toward.
/// Position constants tuned to CropEye dashboard layout.
enum BubbleSource {
  market, // top marquee bar       → below bar, top-left
  weather, // active field badge    → below badge, left side
  farmStatus, // FARM STATUS btn       → left of button, lower-right
  aiHelp, // AI HELP btn           → left of button, upper-right
  farmBoard, // FARM BOARD btn        → left of button, mid-right
  windToggle, // WIND toggle btn       → right of button, lower-left
  aiCam, // AI CAM / Vision       → left of button, upper-right
}

// ─── Config ───────────────────────────────────────────────────────────────────
class FarmBubbleConfig {
  final String id;
  final IconData icon;
  final Color accentColor;
  final String typeLabel;
  final String title;
  final String message;
  final String? ctaLabel;
  final VoidCallback? onCta;
  final VoidCallback? onDismiss;
  final BubbleSource source;
  final Duration? autoDismiss;

  /// Path to an animal GIF (e.g. 'assets/images/animals/pest.gif'). When
  /// set, the dashboard shows the center-screen AnimalPopupOverlay instead
  /// of this compact bubble — see animal_popup.dart. Null (default) keeps
  /// the original small bubble behavior unchanged.
  final String? gifAsset;

  const FarmBubbleConfig({
    required this.id,
    required this.icon,
    required this.accentColor,
    required this.typeLabel,
    required this.title,
    required this.message,
    this.ctaLabel,
    this.onCta,
    this.onDismiss,
    this.source = BubbleSource.farmStatus,
    this.autoDismiss = const Duration(seconds: 10),
    this.gifAsset,
  });

  FarmBubbleConfig copyWith({
    String? id,
    IconData? icon,
    Color? accentColor,
    String? typeLabel,
    String? title,
    String? message,
    String? ctaLabel,
    VoidCallback? onCta,
    VoidCallback? onDismiss,
    BubbleSource? source,
    Duration? autoDismiss,
    String? gifAsset,
  }) =>
      FarmBubbleConfig(
        id: id ?? this.id,
        icon: icon ?? this.icon,
        accentColor: accentColor ?? this.accentColor,
        typeLabel: typeLabel ?? this.typeLabel,
        title: title ?? this.title,
        message: message ?? this.message,
        ctaLabel: ctaLabel ?? this.ctaLabel,
        onCta: onCta ?? this.onCta,
        onDismiss: onDismiss ?? this.onDismiss,
        source: source ?? this.source,
        autoDismiss: autoDismiss ?? this.autoDismiss,
        gifAsset: gifAsset ?? this.gifAsset,
      );
}

// ─── Layer (drop into Stack) ──────────────────────────────────────────────────
class FarmBubblePopupLayer extends StatelessWidget {
  final FarmBubbleConfig? config;
  const FarmBubblePopupLayer({super.key, required this.config});

  @override
  Widget build(BuildContext context) {
    if (config == null) return const SizedBox.shrink();
    return AnimatedOpacity(
      opacity: config != null ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
      child: FarmBubblePopup(config: config!),
    );
  }
}

// ─── Main widget ──────────────────────────────────────────────────────────────
class FarmBubblePopup extends StatefulWidget {
  final FarmBubbleConfig config;
  const FarmBubblePopup({super.key, required this.config});
  @override
  State<FarmBubblePopup> createState() => _FarmBubblePopupState();
}

class _FarmBubblePopupState extends State<FarmBubblePopup>
    with TickerProviderStateMixin {
  late final AnimationController _riseCtrl;
  late final AnimationController _floatCtrl;
  late final AnimationController _progressCtrl;
  late final AnimationController _particleCtrl;
  late final AnimationController _glowCtrl;

  late final Animation<double> _scaleFade;
  late final Animation<Offset> _riseOffset;
  late final Animation<double> _float;
  late final Animation<double> _glowPulse;

  bool _dismissed = false;

  @override
  void initState() {
    super.initState();

    _riseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 550));
    _scaleFade = CurvedAnimation(
        parent: _riseCtrl,
        curve: const Interval(0, 0.6, curve: Curves.easeOut));
    _riseOffset = Tween<Offset>(begin: const Offset(0, 0.5), end: Offset.zero)
        .animate(CurvedAnimation(
            parent: _riseCtrl,
            curve: const Interval(0, 0.8, curve: Curves.easeOutCubic)));

    _floatCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2600))
      ..repeat(reverse: true);
    _float = Tween<double>(begin: 0, end: -5)
        .animate(CurvedAnimation(parent: _floatCtrl, curve: Curves.easeInOut));

    _progressCtrl = AnimationController(vsync: this);

    _particleCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 800));

    _glowCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1500))
      ..repeat(reverse: true);
    _glowPulse = Tween<double>(begin: 0.25, end: 1.0)
        .animate(CurvedAnimation(parent: _glowCtrl, curve: Curves.easeInOut));

    _riseCtrl.forward();
    _particleCtrl.forward();

    final dur = widget.config.autoDismiss;
    if (dur != null) {
      _progressCtrl
        ..duration = dur
        ..forward();
      Future.delayed(dur, _dismiss);
    }
  }

  @override
  void dispose() {
    _riseCtrl.dispose();
    _floatCtrl.dispose();
    _progressCtrl.dispose();
    _particleCtrl.dispose();
    _glowCtrl.dispose();
    super.dispose();
  }

  void _dismiss() {
    if (_dismissed || !mounted) return;
    setState(() => _dismissed = true);
    widget.config.onDismiss?.call();
  }

  // ── Position & tail for each source ──────────────────────────────────────
  _BubbleLayout _layout(Size screen) {
    // ALL popups appear at the same compact position:
    // bottom-center, just above the bottom status bar (height ~65)
    // Never overlaps any button or the field polygon
    return const _BubbleLayout(
      bottom: 72,
      left: 12,
      right: 12,
      tailSide: TailSide.bottom,
      tailOffset: 0.5,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return const SizedBox.shrink();

    final screen = MediaQuery.of(context).size;
    final cfg = widget.config;
    final color = cfg.accentColor;

    return AnimatedBuilder(
      animation:
          Listenable.merge([_riseCtrl, _floatCtrl, _particleCtrl, _glowCtrl]),
      builder: (_, __) => Transform.translate(
        offset: Offset(0, _float.value),
        child: SlideTransition(
          position: _riseOffset,
          child: FadeTransition(
            opacity: _scaleFade,
            child: ScaleTransition(
              scale: _scaleFade,
              alignment: Alignment.bottomCenter,
              child: _buildBubble(cfg, color, screen),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBubble(FarmBubbleConfig cfg, Color color, Size screen) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_particleCtrl.value < 1.0)
          _ParticleBurst(
              progress: _particleCtrl.value,
              color: color,
              side: TailSide.bottom),
        _BubbleCard(
          cfg: cfg, color: color,
          progressCtrl: _progressCtrl,
          glowPulse: _glowPulse.value,
          onDismiss: _dismiss,
          // Use double.infinity — fills whatever width parent Positioned gives
          width: double.infinity,
        ),
      ],
    );
  }

  Alignment _scaleOrigin(TailSide side) {
    switch (side) {
      case TailSide.top:
        return Alignment.topCenter;
      case TailSide.bottom:
        return Alignment.bottomCenter;
      case TailSide.right:
        return Alignment.centerRight;
      case TailSide.left:
        return Alignment.centerLeft;
    }
  }

  CrossAxisAlignment _cross(TailSide side) {
    switch (side) {
      case TailSide.right:
        return CrossAxisAlignment.end;
      case TailSide.left:
        return CrossAxisAlignment.start;
      default:
        return CrossAxisAlignment.start;
    }
  }
}

// ─── Bubble card ──────────────────────────────────────────────────────────────
class _BubbleCard extends StatelessWidget {
  final FarmBubbleConfig cfg;
  final Color color;
  final AnimationController progressCtrl;
  final double glowPulse;
  final VoidCallback onDismiss;
  final double width;

  const _BubbleCard({
    required this.cfg,
    required this.color,
    required this.progressCtrl,
    required this.glowPulse,
    required this.onDismiss,
    required this.width,
  });

  @override
  Widget build(BuildContext context) {
    const cardBg = Colors.white;
    const textDark = Color(0xFF0D1A0D);
    const textMid = Color(0xFF6B7B6B);

    return Container(
      width: width == double.infinity ? null : width,
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withOpacity(0.45), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: color.withOpacity(0.18 + glowPulse * 0.10),
            blurRadius: 14 + glowPulse * 6,
          ),
          const BoxShadow(
            color: Color(0x33000000),
            blurRadius: 8,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12.5),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // ── Single compact row ───────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 8, 8),
            child: Row(children: [
              // Icon
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: color.withOpacity(0.25)),
                ),
                child: Center(child: Icon(cfg.icon, color: color, size: 15)),
              ),
              const SizedBox(width: 8),
              // Text
              Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  TX(cfg.typeLabel.toUpperCase(),
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                          color: color,
                          height: 1)),
                  const SizedBox(height: 1),
                  TX(cfg.message,
                      style: const TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          color: textMid,
                          fontWeight: FontWeight.w500),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                ],
              )),
              const SizedBox(width: 6),
              // CTA button (compact)
              if (cfg.ctaLabel != null)
                GestureDetector(
                  onTap: () {
                    cfg.onCta?.call();
                    onDismiss();
                  },
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    decoration: BoxDecoration(
                      color: color.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(8),
                      border:
                          Border.all(color: color.withOpacity(0.35), width: 1),
                    ),
                    child: TX(cfg.ctaLabel!,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: color)),
                  ),
                ),
              // Close
              const SizedBox(width: 4),
              GestureDetector(
                onTap: onDismiss,
                child: Icon(Icons.close_rounded,
                    size: 14, color: Colors.black.withOpacity(0.3)),
              ),
            ]),
          ),

          // ── Progress bar ─────────────────────────────────────────────
          if (cfg.autoDismiss != null)
            AnimatedBuilder(
              animation: progressCtrl,
              builder: (_, __) => LinearProgressIndicator(
                value: 1.0 - progressCtrl.value,
                minHeight: 2,
                backgroundColor: Colors.transparent,
                valueColor:
                    AlwaysStoppedAnimation<Color>(color.withOpacity(0.45)),
              ),
            ),
        ]),
      ),
    );
  }
}

// ─── Tail / pointer ───────────────────────────────────────────────────────────
enum TailSide { top, bottom, left, right }

class _BubbleTail extends StatelessWidget {
  final Color color;
  final TailSide side;

  /// 0 = start edge, 0.5 = center, 1 = end edge
  final double offset;

  const _BubbleTail({
    required this.color,
    required this.side,
    this.offset = 0.5,
  });

  @override
  Widget build(BuildContext context) {
    const tw = 16.0; // tail width
    const th = 10.0; // tail height

    late final Widget tri;
    late final double w, h;

    switch (side) {
      case TailSide.top:
        w = tw;
        h = th;
        tri = CustomPaint(
            size: Size(w, h), painter: _TriPainter(color: color, dir: _Dir.up));
        break;
      case TailSide.bottom:
        w = tw;
        h = th;
        tri = CustomPaint(
            size: Size(w, h),
            painter: _TriPainter(color: color, dir: _Dir.down));
        break;
      case TailSide.right:
        w = th;
        h = tw;
        tri = CustomPaint(
            size: Size(w, h),
            painter: _TriPainter(color: color, dir: _Dir.right));
        break;
      case TailSide.left:
        w = th;
        h = tw;
        tri = CustomPaint(
            size: Size(w, h),
            painter: _TriPainter(color: color, dir: _Dir.left));
        break;
    }

    final isHoriz = side == TailSide.left || side == TailSide.right;
    return Align(
      alignment:
          isHoriz ? Alignment(0, offset * 2 - 1) : Alignment(offset * 2 - 1, 0),
      child: tri,
    );
  }
}

enum _Dir { up, down, left, right }

class _TriPainter extends CustomPainter {
  final Color color;
  final _Dir dir;
  const _TriPainter({required this.color, required this.dir});

  @override
  void paint(Canvas c, Size s) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final path = Path();
    switch (dir) {
      case _Dir.up: // points upward
        path.moveTo(s.width / 2, 0);
        path.lineTo(0, s.height);
        path.lineTo(s.width, s.height);
        break;
      case _Dir.down: // points downward
        path.moveTo(0, 0);
        path.lineTo(s.width, 0);
        path.lineTo(s.width / 2, s.height);
        break;
      case _Dir.right: // points right (→ toward source)
        path.moveTo(0, 0);
        path.lineTo(0, s.height);
        path.lineTo(s.width, s.height / 2);
        break;
      case _Dir.left: // points left (← toward source)
        path.moveTo(s.width, 0);
        path.lineTo(s.width, s.height);
        path.lineTo(0, s.height / 2);
        break;
    }
    path.close();
    c.drawPath(path, p);
  }

  @override
  bool shouldRepaint(_TriPainter old) => old.color != color;
}

// ─── Particle burst ───────────────────────────────────────────────────────────
class _ParticleBurst extends StatelessWidget {
  final double progress;
  final Color color;
  final TailSide side;
  const _ParticleBurst(
      {required this.progress, required this.color, required this.side});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 52,
        height: 52,
        child: CustomPaint(
            painter: _ParticlePainter(progress: progress, color: color)),
      );
}

class _ParticlePainter extends CustomPainter {
  final double progress;
  final Color color;
  static const _count = 10;
  const _ParticlePainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()..style = PaintingStyle.fill;
    final rng = math.Random(99);
    for (int i = 0; i < _count; i++) {
      final angle = (math.pi * 2 / _count) * i + rng.nextDouble() * 0.5;
      final radius = (16 + rng.nextDouble() * 14) * progress;
      final alpha = (1.0 - progress).clamp(0.0, 1.0);
      final dot = (2.2 + rng.nextDouble() * 2.0) * (1 - progress * 0.4);
      paint.color = color.withOpacity(alpha * 0.8);
      canvas.drawCircle(
        center + Offset(math.cos(angle) * radius, math.sin(angle) * radius),
        dot,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_ParticlePainter o) => o.progress != progress;
}

// ─── Layout data ─────────────────────────────────────────────────────────────
class _BubbleLayout {
  final double? top, bottom, left, right, width;
  final TailSide tailSide;
  final double tailOffset; // 0..1 along the edge

  const _BubbleLayout({
    this.top,
    this.bottom,
    this.left,
    this.right,
    this.width,
    required this.tailSide,
    this.tailOffset = 0.25,
  });
}
