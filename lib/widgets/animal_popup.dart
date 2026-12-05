import 'package:flutter/material.dart';
import 'farm_bubble_popup.dart' show FarmBubbleConfig;

import 'tx.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  ANIMAL POPUP OVERLAY — center-screen version of the engage-tip popup
//
//  Uses the exact same trigger data (FarmBubbleConfig) as the compact
//  bottom bubble in farm_bubble_popup.dart — same 9 tip categories, same
//  idle timer in dashboard_screen.dart — but rendered as a large centered
//  card with an animal GIF, for whichever configs set
//  FarmBubbleConfig.gifAsset. Configs that leave gifAsset null keep using
//  the original compact bubble untouched.
//
//  Sizing note: the animal GIF is deliberately NOT boxed inside the card's
//  own width — it's rendered as a large mascot bursting out above the top
//  edge (same trick as the Today's Plan intro card's chicken), sized off
//  the screen width rather than the card. Boxing a 16:9 GIF inside a
//  fixed-width card with BoxFit.contain caps its size at that card's
//  width no matter how tall the box is, so making the animal genuinely
//  bigger meant getting it out of that box rather than just enlarging the
//  box.
//
//  Image.asset has an errorBuilder fallback to the config's plain Material
//  icon, so a wrong/missing asset path degrades gracefully instead of
//  crashing.
// ═══════════════════════════════════════════════════════════════════════════

class AnimalPopupOverlay extends StatefulWidget {
  final FarmBubbleConfig config;
  final VoidCallback onDismissed;
  const AnimalPopupOverlay(
      {super.key, required this.config, required this.onDismissed});

  @override
  State<AnimalPopupOverlay> createState() => _AnimalPopupOverlayState();
}

class _AnimalPopupOverlayState extends State<AnimalPopupOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _popCtrl;
  late final Animation<double> _scale;
  late final Animation<double> _fade;
  late final AnimationController _progressCtrl;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _popCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 420));
    _scale = CurvedAnimation(parent: _popCtrl, curve: Curves.easeOutBack);
    _fade = CurvedAnimation(
        parent: _popCtrl, curve: const Interval(0, 0.5, curve: Curves.easeOut));
    _popCtrl.forward();

    _progressCtrl = AnimationController(vsync: this);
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
    _popCtrl.dispose();
    _progressCtrl.dispose();
    super.dispose();
  }

  void _dismiss() {
    if (_dismissed || !mounted) return;
    setState(() => _dismissed = true);
    widget.onDismissed();
    widget.config.onDismiss?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return const SizedBox.shrink();
    final cfg = widget.config;
    final color = cfg.accentColor;

    // Card and mascot both scale off screen width, capped so nothing ever
    // pushes past the screen edges even on the smallest phones.
    final screenW = MediaQuery.of(context).size.width;
    final cardW = (screenW - 32).clamp(260.0, 420.0);
    final mascotW = (cardW * 0.95).clamp(220.0, 300.0);
    final mascotH = mascotW * 135 / 240; // matches the 240x135 source GIFs
    // How far the card is pushed down to leave room for the mascot above
    // it — only a small foot-touch overlap onto the card now, not enough
    // to reach the title text.
    final topReserve = mascotH - (mascotH * 0.12);

    return Positioned.fill(
      child: Stack(children: [
        // Scrim — tap outside the card to dismiss
        FadeTransition(
          opacity: _fade,
          child: GestureDetector(
            onTap: _dismiss,
            child: Container(color: Colors.black.withOpacity(0.45)),
          ),
        ),
        Center(
          child: FadeTransition(
            opacity: _fade,
            child: ScaleTransition(
              scale: _scale,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.topCenter,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: topReserve),
                    child: GestureDetector(
                      onTap: () {}, // swallow so the scrim behind doesn't catch it
                      child: _card(cfg, color, cardW),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    child: IgnorePointer(
                      child: cfg.gifAsset != null
                          ? Image.asset(cfg.gifAsset!,
                              width: mascotW,
                              fit: BoxFit.contain,
                              cacheWidth: (mascotW * 2).round().clamp(160, 480),
                              errorBuilder: (_, __, ___) =>
                                  Icon(cfg.icon, size: mascotW * 0.4, color: color))
                          : Icon(cfg.icon, size: mascotW * 0.4, color: color),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _card(FarmBubbleConfig cfg, Color color, double width) => Container(
        width: width,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withOpacity(0.25),
                blurRadius: 30,
                offset: const Offset(0, 12)),
          ],
        ),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(
                  child: TX(cfg.typeLabel.toUpperCase(),
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                          color: color)),
                ),
                GestureDetector(
                  onTap: _dismiss,
                  child: const Icon(Icons.close_rounded,
                      size: 20, color: Colors.black38),
                ),
              ]),
              const SizedBox(height: 8),
              TX(cfg.title,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w900, color: Colors.black87)),
              const SizedBox(height: 8),
              TX(cfg.message,
                  style: const TextStyle(fontSize: 14.5, height: 1.4, color: Colors.black54)),
              if (cfg.ctaLabel != null) ...[
                const SizedBox(height: 16),
                SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        cfg.onCta?.call();
                        _dismiss();
                      },
                      style: ElevatedButton.styleFrom(
                          backgroundColor: color,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12))),
                      child: TX(cfg.ctaLabel!,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    )),
              ],
              if (cfg.autoDismiss != null) ...[
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: AnimatedBuilder(
                    animation: _progressCtrl,
                    builder: (_, __) => LinearProgressIndicator(
                      value: 1.0 - _progressCtrl.value,
                      minHeight: 4,
                      backgroundColor: Colors.black.withOpacity(0.06),
                      valueColor: AlwaysStoppedAnimation<Color>(color.withOpacity(0.5)),
                    ),
                  ),
                ),
              ],
            ]),
      );
}
