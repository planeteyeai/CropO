import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ════════════════════════════════════════════════════════════════════════════
//  FARMER ANIMATIONS
//  1. FarmerSplashOverlay  — walk-in GIF on dashboard open
//  2. FarmerGreetingBubble — hi bubble from bottom-right
//  3. TourWrapper / TourKeys — spotlight tour using real widget GlobalKeys
// ════════════════════════════════════════════════════════════════════════════

// ─────────────────────────────────────────────────────────────────────────
// 1. FARMER SPLASH OVERLAY
// ─────────────────────────────────────────────────────────────────────────
class FarmerSplashOverlay extends StatefulWidget {
  final VoidCallback onDone;
  const FarmerSplashOverlay({super.key, required this.onDone});
  @override
  State<FarmerSplashOverlay> createState() => _FarmerSplashOverlayState();
}

class _FarmerSplashOverlayState extends State<FarmerSplashOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
    _opacity = CurvedAnimation(parent: _ctrl, curve: Curves.easeIn);
    _slide = Tween<Offset>(begin: const Offset(0, 0.25), end: Offset.zero)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOut));
    _ctrl.forward();
    Future.delayed(const Duration(milliseconds: 3000), () {
      if (mounted) _ctrl.reverse().then((_) { if (mounted) widget.onDone(); });
    });
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: IgnorePointer(
      child: FadeTransition(
        opacity: _opacity,
        child: SlideTransition(
          position: _slide,
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter, end: Alignment.bottomCenter,
                colors: [Colors.black.withOpacity(0.55), Colors.black.withOpacity(0.12)],
              ),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Image.asset('assets/images/farmer_walk.gif', height: 220, fit: BoxFit.contain),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: Colors.white.withOpacity(0.3)),
                ),
                child: const Text('Welcome to your farm! 🌾',
                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
              ),
            ]),
          ),
        ),
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────
// 2. FARMER GREETING BUBBLE
// ─────────────────────────────────────────────────────────────────────────
class FarmerGreetingBubble extends StatefulWidget {
  final VoidCallback onDismiss;
  const FarmerGreetingBubble({super.key, required this.onDismiss});
  @override
  State<FarmerGreetingBubble> createState() => _FarmerGreetingBubbleState();
}

class _FarmerGreetingBubbleState extends State<FarmerGreetingBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<Offset> _slide;
  late final Animation<double> _fade;
  Timer? _timer;

  final List<String> _msgs = [
    'Hi! 👋 What do you\nwant to do today?',
    'Good to see you! 🌱\nYour crops are waiting!',
    'Hello! 🌾 Ready to\ncheck your field?',
    'Hey! 🚜 Let\'s tend\nto your farm!',
  ];
  late final String _msg;

  @override
  void initState() {
    super.initState();
    _msg = (_msgs..shuffle()).first;
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 500));
    _slide = Tween<Offset>(begin: const Offset(0, 1.5), end: Offset.zero)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.elasticOut));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeIn);
    _ctrl.forward();
    _timer = Timer(const Duration(seconds: 5), _dismiss);
  }

  void _dismiss() {
    if (!mounted) return;
    _ctrl.reverse().then((_) { if (mounted) widget.onDismiss(); });
  }

  @override
  void dispose() { _timer?.cancel(); _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Positioned(
    bottom: 90, right: 12,
    child: GestureDetector(
      onTap: _dismiss,
      child: SlideTransition(
        position: _slide,
        child: FadeTransition(
          opacity: _fade,
          child: SizedBox(
            width: 190,
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF1B5E20),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(16), topRight: Radius.circular(16),
                    bottomLeft: Radius.circular(16), bottomRight: Radius.circular(4),
                  ),
                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.25),
                      blurRadius: 10, offset: const Offset(0, 4))],
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_msg, style: const TextStyle(color: Colors.white, fontSize: 13,
                      fontWeight: FontWeight.w700, height: 1.4)),
                  const SizedBox(height: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: Colors.white.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(8)),
                    child: const Text('Tap to dismiss',
                        style: TextStyle(color: Colors.white60, fontSize: 9)),
                  ),
                ]),
              ),
              CustomPaint(size: const Size(12, 8), painter: _TailPainter()),
              Image.asset('assets/images/farmer_hi.gif', height: 120, fit: BoxFit.contain),
            ]),
          ),
        ),
      ),
    ),
  );
}

class _TailPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()..moveTo(0,0)..lineTo(size.width,0)
            ..lineTo(size.width*0.5,size.height)..close(),
      Paint()..color = const Color(0xFF1B5E20),
    );
  }
  @override bool shouldRepaint(_) => false;
}

// ─────────────────────────────────────────────────────────────────────────
// 3. TOUR — GlobalKey-based spotlight that reads real widget positions
// ─────────────────────────────────────────────────────────────────────────

/// Holds GlobalKeys for every UI element the tour spotlights
class TourKeys {
  final GlobalKey activeField;
  final GlobalKey weather;
  final GlobalKey gear;
  final GlobalKey aiHelp;
  final GlobalKey farmBoard;
  final GlobalKey mapLayers;
  final GlobalKey myLands;
  final GlobalKey droneView;
  final GlobalKey leftFab;
  final GlobalKey askO;
  final GlobalKey assist;

  const TourKeys({
    required this.activeField,
    required this.weather,
    required this.gear,
    required this.aiHelp,
    required this.farmBoard,
    required this.mapLayers,
    required this.myLands,
    required this.droneView,
    required this.leftFab,
    required this.askO,
    required this.assist,
  });
}

enum _SpotShape { circle, roundedRect }

enum _Mood { wave, point, think, happy, explain, cheer }

/// What the user must do to advance a step.
enum _Gesture {
  none,      // just read + tap Next
  tap,       // tap the highlighted target
  doubleTap, // double-tap the highlighted target
}

class _Step {
  final String id;
  final String title;
  final String description;
  final String actionHint;
  final GlobalKey Function(TourKeys) keyOf;   // which key to spotlight
  final _SpotShape shape;
  final _Mood mood;
  final double padding;          // extra padding around the widget rect
  final _Gesture gesture;        // gesture the user must perform on the target
  final bool allowNext;          // also allow the Next button (fallback)

  const _Step({
    required this.id,
    required this.title,
    required this.description,
    this.actionHint = '',
    required this.keyOf,
    this.shape = _SpotShape.circle,
    this.mood = _Mood.explain,
    this.padding = 12,
    this.gesture = _Gesture.none,
    this.allowNext = true,
  });
}

List<_Step> _buildSteps() => [
  // ── 1a: Active field — TAP to open all fields ─────────────────────
  _Step(
    id: 'active_field_tap',
    title: '🌱 Active Field',
    description: 'This is your currently selected field — its name and crop at a glance.\n\nTap it to open all your fields and switch between them.',
    actionHint: 'Tap Next to continue →',
    keyOf: (k) => k.activeField,
    shape: _SpotShape.roundedRect,
    mood: _Mood.point,
    padding: 16,
    gesture: _Gesture.none,
    allowNext: true,
  ),
  // ── 1b: Active field — DOUBLE-TAP for cinema mode ─────────────────
  _Step(
    id: 'active_field_double',
    title: '🎬 Cinema Mode',
    description: 'Double-tap the field to enter cinema mode — a full immersive view of your farm.',
    actionHint: 'Tap Next to continue →',
    keyOf: (k) => k.activeField,
    shape: _SpotShape.roundedRect,
    mood: _Mood.happy,
    padding: 16,
    gesture: _Gesture.none,
    allowNext: true,
  ),
  // ── 2: Live weather — TAP to open detail, then close ──────────────
  _Step(
    id: 'weather',
    title: '⛅ Live Weather',
    description: 'Real-time weather for your exact field. Tap it to open the full forecast — hourly data and smart irrigation advice.',
    actionHint: 'Tap Next to continue →',
    keyOf: (k) => k.weather,
    shape: _SpotShape.roundedRect,
    mood: _Mood.explain,
    padding: 14,
    gesture: _Gesture.none,
    allowNext: true,
  ),
  // ── 3a: FAB cluster — DOUBLE-TAP to cycle clusters ────────────────
  _Step(
    id: 'fab_double',
    title: '🟢 Feature Clusters',
    description: 'This one button gives you 3 clusters: AI Help, Farm Board, Farm Status.\n\nDouble-tap it to morph the icon to the next cluster.',
    actionHint: 'Tap Next to continue →',
    keyOf: (k) => k.gear,
    shape: _SpotShape.circle,
    mood: _Mood.point,
    padding: 8,
    gesture: _Gesture.none,
    allowNext: true,
  ),
  // ── 3b: FAB cluster — SINGLE-TAP to expand options ────────────────
  _Step(
    id: 'fab_single',
    title: '✨ Open a Cluster',
    description: 'Tap it once to expand the current cluster into its 3 tools — tap again to collapse.',
    actionHint: 'Tap Next to continue →',
    keyOf: (k) => k.gear,
    shape: _SpotShape.circle,
    mood: _Mood.think,
    padding: 8,
    gesture: _Gesture.none,
    allowNext: true,
  ),
  // ── 4: Assist (AI chatbot) ────────────────────────────────────────
  _Step(
    id: 'assist',
    title: '🤝 Assist — AI Chatbot',
    description: 'Tap Assist to open your personal farm AI. Ask anything about your crop — soil, irrigation, fertilizer, pests — it answers using your real field data.',
    actionHint: 'Tap Next to continue →',
    keyOf: (k) => k.assist,
    shape: _SpotShape.circle,
    mood: _Mood.explain,
    padding: 8,
    gesture: _Gesture.none,
    allowNext: true,
  ),
  // ── 5: AskO (bottom-bar middle) — location/plot toggle ────────────
  _Step(
    id: 'asko',
    title: '🌀 Ask O',
    description: 'The Ask O button in the middle of the bottom bar. Tap it to jump the map to your current location — tap again to fly back to your plot.',
    actionHint: 'Tap Next to continue →',
    keyOf: (k) => k.askO,
    shape: _SpotShape.circle,
    mood: _Mood.wave,
    padding: 8,
    gesture: _Gesture.none,
    allowNext: true,
  ),
  // ── 6a: 3D / 2D — TAP to switch view ──────────────────────────────
  _Step(
    id: 'view_toggle',
    title: '🚁 3D / 2D View',
    description: 'Switch between flat 2D satellite and a cinematic 3D drone view.\n\nTap it to tilt your field into a 3D drone view.',
    actionHint: 'Tap Next to continue →',
    keyOf: (k) => k.droneView,
    shape: _SpotShape.roundedRect,
    mood: _Mood.point,
    padding: 8,
    gesture: _Gesture.none,
    allowNext: true,
  ),
  // ── 6b: Wind (single button, no cluster) ──────────────────────────
  _Step(
    id: 'wind',
    title: '💨 Wind Layer',
    description: 'This button toggles the live wind layer — see real-time wind direction and speed flowing across your field. Tap it any time to turn the wind overlay on or off.',
    actionHint: 'Tap Next to finish →',
    keyOf: (k) => k.leftFab,
    shape: _SpotShape.circle,
    mood: _Mood.explain,
    padding: 8,
    gesture: _Gesture.none,
    allowNext: true,
  ),
  // ── 7: Done ───────────────────────────────────────────────────────
  _Step(
    id: 'done',
    title: '🎉 You\'re Ready!',
    description: 'That\'s every feature of CropO.\n\nGo grow smarter — your AI farm assistant is always here!',
    actionHint: 'Start farming! 🚜',
    keyOf: (k) => k.activeField,
    shape: _SpotShape.roundedRect,
    mood: _Mood.cheer,
    padding: 0,
    gesture: _Gesture.none,
    allowNext: true,
  ),
];

/// Gets the bounding rect of a widget by GlobalKey in screen coordinates.
/// Returns null if the key is not yet attached.
Rect? _rectFromKey(GlobalKey key) {
  final ctx = key.currentContext;
  if (ctx == null) return null;
  final box = ctx.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;
  final pos = box.localToGlobal(Offset.zero);
  return pos & box.size;
}

// ─────────────────────────────────────────────────────────────────────────
// TourWrapper  — public widget used by dashboard_screen
// ─────────────────────────────────────────────────────────────────────────
class TourWrapper extends StatefulWidget {
  final TourKeys tourKeys;
  final void Function(String stepId)? onStepChanged;
  /// (legacy, optional) fired when a gesture step's action should run.
  final void Function(String stepId, bool isDoubleTap)? onStepAction;
  final VoidCallback onComplete;

  const TourWrapper({
    super.key,
    required this.tourKeys,
    this.onStepChanged,
    this.onStepAction,
    required this.onComplete,
  });

  @override
  State<TourWrapper> createState() => _TourWrapperState();
}

class _TourWrapperState extends State<TourWrapper> with TickerProviderStateMixin {
  final List<_Step> _steps = _buildSteps();
  int _idx = 0;

  late AnimationController _spotCtrl;
  late AnimationController _cardCtrl;
  late Animation<double> _spotScale;
  late Animation<double> _cardFade;
  late Animation<Offset> _cardSlide;
  late Animation<double> _farmerBounce;
  late AnimationController _pulseCtrl;
  late Animation<double> _pulse;

  // Cached spotlight rect — resolved from GlobalKey each step
  Rect? _spotRect;

  _Step get _step => _steps[_idx];
  bool get _isLast => _idx == _steps.length - 1;

  Color get _color {
    switch (_step.mood) {
      case _Mood.wave:    return const Color(0xFF4CAF50);
      case _Mood.point:   return const Color(0xFF2196F3);
      case _Mood.think:   return const Color(0xFF9C27B0);
      case _Mood.happy:   return const Color(0xFFFFC107);
      case _Mood.explain: return const Color(0xFF00BCD4);
      case _Mood.cheer:   return const Color(0xFF4CAF50);
    }
  }

  @override
  void initState() {
    super.initState();
    _spotCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 450));
    _spotScale = CurvedAnimation(parent: _spotCtrl, curve: Curves.easeOutBack);

    _cardCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
    _cardFade = CurvedAnimation(parent: _cardCtrl, curve: Curves.easeIn);
    _cardSlide = Tween<Offset>(begin: const Offset(0, 0.10), end: Offset.zero)
        .animate(CurvedAnimation(parent: _cardCtrl, curve: Curves.easeOut));
    _farmerBounce = Tween<double>(begin: 0.82, end: 1.0)
        .animate(CurvedAnimation(parent: _cardCtrl, curve: Curves.elasticOut));

    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))
      ..repeat(reverse: true);
    _pulse = Tween<double>(begin: 0.0, end: 1.0)
        .animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));

    // Wait one frame so all widgets are laid out, then resolve & animate in
    WidgetsBinding.instance.addPostFrameCallback((_) => _resolveAndAnimateIn());
  }

  void _resolveAndAnimateIn() {
    final key = _step.keyOf(widget.tourKeys);
    final rawRect = _rectFromKey(key);
    if (rawRect != null) {
      final p = _step.padding;
      Rect spotRect;

      if (_step.shape == _SpotShape.circle) {
        // For circle steps, spotlight the full trigger column:
        //   54px button + 4px gap + ~13px label = ~71px total height.
        // Using 71.0 here ensures btnTop aligns with the top of the button
        // AND the bottom of the spotlight extends below the label — so both
        // the feature symbol AND its name are fully inside the glow ring.
        // Right-side FABs (ClusterFab): trigger is at bottom-RIGHT of sizeBox.
        // Left-side FAB: trigger is at bottom-LEFT of its container.
        const btnSize = 71.0;
        final isLeftSide = _step.id == 'left_fab';
        final btnLeft = isLeftSide
            ? rawRect.left
            : rawRect.right - btnSize;
        final btnTop  = rawRect.bottom - btnSize;
        spotRect = Rect.fromLTWH(
          btnLeft - p, btnTop - p,
          btnSize + p * 2, btnSize + p * 2,
        );
      } else {
        spotRect = Rect.fromLTWH(
          rawRect.left - p, rawRect.top - p,
          rawRect.width + p * 2, rawRect.height + p * 2,
        );
      }

      setState(() => _spotRect = spotRect);
    } else {
      // Key not found — use a small centre rect as fallback
      final s = MediaQuery.of(context).size;
      setState(() => _spotRect = Rect.fromCenter(
          center: Offset(s.width / 2, s.height / 2), width: 80, height: 80));
    }
    widget.onStepChanged?.call(_step.id);
    _spotCtrl.forward(from: 0);
    _cardCtrl.forward(from: 0);
  }

  Future<void> _next() async {
    if (_isLast) { widget.onComplete(); return; }
    await _cardCtrl.reverse();
    await _spotCtrl.reverse();
    if (!mounted) return;
    setState(() => _idx++);
    // One frame for cluster FABs to appear before we read their key
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _resolveAndAnimateIn();
    });
  }

  Future<void> _prev() async {
    if (_idx == 0) return;
    await _cardCtrl.reverse();
    await _spotCtrl.reverse();
    if (!mounted) return;
    setState(() => _idx--);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _resolveAndAnimateIn();
    });
  }

  void _skip() => widget.onComplete();

  @override
  void dispose() {
    _spotCtrl.dispose(); _cardCtrl.dispose(); _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final spot = _spotRect;
    if (spot == null) return const SizedBox.shrink();

    final color = _color;

    // Decide where the card goes — above or below spotlight
    final cardBelow = spot.top < size.height * 0.52;
    final topPad = MediaQuery.of(context).padding.top;
    final cardTop = cardBelow
        ? math.min(spot.bottom + 14, size.height - 290.0)
        : math.max(spot.top - 300, topPad + 50.0);

    return Positioned.fill(
      child: Material(
        type: MaterialType.transparency,
        child: Stack(children: [
          // ── Dark overlay with spotlight hole ──────────────────
          AnimatedBuilder(
            animation: Listenable.merge([_spotScale, _pulse]),
            builder: (_, __) => CustomPaint(
              size: size,
              painter: _OverlayPainter(
                spot: spot, shape: _step.shape,
                scale: _spotScale.value,
              ),
            ),
          ),

          // ── Glowing ring ──────────────────────────────────────
          AnimatedBuilder(
            animation: Listenable.merge([_spotScale, _pulse]),
            builder: (_, __) => CustomPaint(
              size: size,
              painter: _RingPainter(
                spot: spot, shape: _step.shape,
                scale: _spotScale.value, pulse: _pulse.value, color: color,
              ),
            ),
          ),

          // ── Progress dots + Skip button (top) ─────────────────
          Positioned(
            top: topPad + 8, left: 16, right: 16,
            child: FadeTransition(
              opacity: _cardFade,
              child: Row(children: [
                Expanded(
                  child: Row(
                    children: List.generate(_steps.length, (i) {
                      final active = i == _idx;
                      final done = i < _idx;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        margin: const EdgeInsets.only(right: 4),
                        width: active ? 22 : 6, height: 6,
                        decoration: BoxDecoration(
                          color: done ? Colors.greenAccent
                              : active ? Colors.white : Colors.white30,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      );
                    }),
                  ),
                ),
                GestureDetector(
                  onTap: _skip,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white38),
                    ),
                    child: const Text('Skip tour',
                        style: TextStyle(color: Colors.white, fontSize: 12,
                            fontWeight: FontWeight.w700)),
                  ),
                ),
              ]),
            ),
          ),

          // ── Farmer + speech card ──────────────────────────────
          Positioned(
            top: cardTop, left: 10, right: 10,
            child: FadeTransition(
              opacity: _cardFade,
              child: SlideTransition(
                position: _cardSlide,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // Farmer GIF
                    ScaleTransition(
                      scale: _farmerBounce,
                      alignment: Alignment.bottomCenter,
                      child: Stack(alignment: Alignment.bottomCenter, children: [
                        Container(
                          width: 72, height: 20,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(40),
                            boxShadow: [BoxShadow(
                                color: color.withOpacity(0.55), blurRadius: 22)],
                          ),
                        ),
                        Image.asset('assets/images/farmer_hi.gif',
                            height: 112, fit: BoxFit.contain),
                      ]),
                    ),
                    const SizedBox(width: 8),
                    // Speech card
                    Expanded(child: _buildCard(color)),
                  ],
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _buildCard(Color color) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [BoxShadow(
            color: color.withOpacity(0.35), blurRadius: 22, offset: const Offset(0, 8))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Header bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: color,
            borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(20), topRight: Radius.circular(20)),
          ),
          child: Text(_step.title, style: const TextStyle(
              color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
        ),
        // Description
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 4),
          child: Text(_step.description, style: const TextStyle(
              color: Color(0xFF2C2C2C), fontSize: 12.5, height: 1.55)),
        ),
        if (_step.actionHint.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 2),
            child: Row(children: [
              Container(width: 5, height: 5,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
              const SizedBox(width: 6),
              Expanded(child: Text(_step.actionHint, style: TextStyle(
                  color: color, fontSize: 11, fontWeight: FontWeight.w700))),
            ]),
          ),
        // Nav buttons
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: Row(children: [
            if (_idx > 0)
              GestureDetector(
                onTap: _prev,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(12)),
                  child: const Icon(Icons.arrow_back_ios_new_rounded,
                      size: 14, color: Colors.black54),
                ),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: GestureDetector(
                onTap: _next,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [BoxShadow(color: color.withOpacity(0.4),
                        blurRadius: 12, offset: const Offset(0, 4))],
                  ),
                  child: Center(child: Text(
                    _isLast ? '🎉  Let\'s Farm!' : 'Next →',
                    style: const TextStyle(color: Colors.white,
                        fontSize: 13, fontWeight: FontWeight.w800),
                  )),
                ),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
// Dark overlay with circular or rounded-rect transparent hole
// ─────────────────────────────────────────────────────────────────────────
class _OverlayPainter extends CustomPainter {
  final Rect spot;
  final _SpotShape shape;
  final double scale;

  const _OverlayPainter({required this.spot, required this.shape, required this.scale});

  @override
  void paint(Canvas canvas, Size size) {
    final scaledRect = Rect.fromCenter(
      center: spot.center,
      width: spot.width * scale,
      height: spot.height * scale,
    );
    final full = Path()..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final hole = shape == _SpotShape.circle
        ? (Path()..addOval(Rect.fromCircle(
            center: scaledRect.center,
            radius: math.min(scaledRect.width, scaledRect.height) / 2)))
        : (Path()..addRRect(RRect.fromRectAndRadius(scaledRect, const Radius.circular(18))));
    canvas.drawPath(
      Path.combine(PathOperation.difference, full, hole),
      Paint()..color = Colors.black.withOpacity(0.74),
    );
  }

  @override
  bool shouldRepaint(_OverlayPainter o) => o.spot != spot || o.scale != scale;
}

// ─────────────────────────────────────────────────────────────────────────
// Glowing animated ring around the spotlight
// ─────────────────────────────────────────────────────────────────────────
class _RingPainter extends CustomPainter {
  final Rect spot;
  final _SpotShape shape;
  final double scale, pulse;
  final Color color;

  const _RingPainter({
    required this.spot, required this.shape,
    required this.scale, required this.pulse, required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final scaledRect = Rect.fromCenter(
      center: spot.center,
      width: spot.width * scale,
      height: spot.height * scale,
    );
    final glowPaint = Paint()
      ..color = color.withOpacity(0.45 + pulse * 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0 + pulse * 4.0
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 + pulse * 8);
    final solidPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;

    if (shape == _SpotShape.circle) {
      final r = math.min(scaledRect.width, scaledRect.height) / 2;
      canvas.drawCircle(scaledRect.center, r, glowPaint);
      canvas.drawCircle(scaledRect.center, r, solidPaint);
    } else {
      final rr = RRect.fromRectAndRadius(scaledRect, const Radius.circular(18));
      canvas.drawRRect(rr, glowPaint);
      canvas.drawRRect(rr, solidPaint);
    }
  }

  @override
  bool shouldRepaint(_RingPainter o) => o.scale != scale || o.pulse != pulse || o.color != color;
}

// ─────────────────────────────────────────────────────────────────────────
// Legacy compat shims
// ─────────────────────────────────────────────────────────────────────────
class FarmerAppTour extends StatelessWidget {
  final VoidCallback onComplete;
  const FarmerAppTour({super.key, required this.onComplete});
  static Future<bool> shouldShow() async => true;
  static Future<void> markDone() async {}
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class FarmerTourOverlay extends StatelessWidget {
  final VoidCallback onComplete;
  const FarmerTourOverlay({super.key, required this.onComplete});
  static Future<bool> shouldShow() async => true;
  static Future<void> markDone() async {}
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
