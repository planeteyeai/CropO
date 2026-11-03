import 'package:flutter/material.dart';
import '../../services/subscription_service.dart';
import '../../screens/paywall_screen.dart';
import '../tx.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  LOCKED CHAT SHEET
//
//  A chatbot-specific locked state — matches AskO's own bottom-sheet
//  shape and colour language (light-blue body, dark-navy gradient
//  header) instead of the generic dark-scrim LockedScreenOverlay used
//  elsewhere. A lock badge sits on the header where AskO's avatar
//  normally shows, so this reads as "the chat, locked" rather than a
//  totally different, unrelated locked-screen treatment.
// ═══════════════════════════════════════════════════════════════════════════

/// A short "why unlock this" bullet list — shared by lockedLayerCard and
/// LockedScreenOverlay so the empty space below the Unlock button
/// actually makes the case for upgrading, instead of a blank screen.
Widget featureBenefitsList(String featureCode, PlanTheme theme) {
  final benefits = featureBenefits(featureCode);
  if (benefits.isEmpty) return const SizedBox.shrink();
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: benefits.map((b) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.check_circle_rounded, size: 16, color: theme.base),
        const SizedBox(width: 8),
        Expanded(child: TX(b, style: const TextStyle(fontSize: 12.5, color: Color(0xFF4A4A4A), height: 1.35, fontFamily: 'sans-serif', decoration: TextDecoration.none))),
      ]),
    )).toList(),
  );
}

Widget lockedChatSheet(BuildContext context, {required String featureLabel}) {
  const bgLight = Color(0xFFF0F6FF);
  const bgDark = Color(0xFF0D1B2A);
  const blue = Color(0xFF1565C0);
  final requiredPlan = paywallPlanCode(kFeatureRequiredPlan['ai_chatbot']);
  final theme = themeForPlan(requiredPlan);
  final planLabel = requiredPlan[0].toUpperCase() + requiredPlan.substring(1);

  return Container(
    height: MediaQuery.of(context).size.height * 0.6,
    decoration: const BoxDecoration(
      color: bgLight,
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    child: Column(children: [
      Center(
        child: Container(
          margin: const EdgeInsets.only(top: 10, bottom: 4),
          width: 40, height: 4,
          decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
        ),
      ),
      Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [bgDark, Color(0xFF1A3A5C)],
              begin: Alignment.topLeft, end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [BoxShadow(color: blue.withOpacity(0.3), blurRadius: 12, offset: const Offset(0, 4))],
        ),
        child: Row(children: [
          Container(
            width: 40, height: 40,
            decoration: BoxDecoration(color: Colors.white.withOpacity(0.12), shape: BoxShape.circle),
            alignment: Alignment.center,
            child: const Icon(Icons.lock_rounded, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: TX('AskO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16, fontFamily: 'sans-serif', decoration: TextDecoration.none)),
          ),
        ]),
      ),
      Expanded(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 64, height: 64,
                decoration: BoxDecoration(color: theme.base.withOpacity(0.15), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Icon(Icons.lock_rounded, color: theme.base, size: 30),
              ),
              const SizedBox(height: 16),
              TX('$featureLabel is locked', textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF1B1B1B), fontFamily: 'sans-serif', decoration: TextDecoration.none)),
              const SizedBox(height: 6),
              TX('Ask AskO anything about your farm — available on $planLabel and above.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade600, height: 1.4, fontFamily: 'sans-serif', decoration: TextDecoration.none)),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: featureBenefitsList('ai_chatbot', theme),
              ),
              const SizedBox(height: 4),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.base, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: () {
                  Navigator.of(context).pop();
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => PaywallScreen(requiredPlan: requiredPlan, featureLabel: featureLabel)));
                },
                child: const TX('View Plans', style: TextStyle(fontWeight: FontWeight.w800, fontFamily: 'sans-serif', decoration: TextDecoration.none)),
              ),
            ]),
          ),
        ),
      ),
    ]),
  );
}


// ═══════════════════════════════════════════════════════════════════════════
//  LOCKED SCREEN OVERLAY
//
//  "Show the feature, then show the lock" — the screen a farmer taps
//  always actually opens, rather than silently refusing to navigate.
//  If the feature isn't active on their plan, its real content renders
//  dimmed and non-interactive underneath a lock badge; tapping the badge
//  is the only way in, straight to the paywall for that feature. This
//  matches how the individual "layer" cards already behave — applied
//  here to whole screens instead of just one card within a screen.
// ═══════════════════════════════════════════════════════════════════════════

class LockedScreenOverlay extends StatelessWidget {
  final String featureCode;
  final String featureLabel;
  final Widget child;

  const LockedScreenOverlay({
    super.key,
    required this.featureCode,
    required this.featureLabel,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (SubscriptionService.isFeatureActive(featureCode)) return child;

    final requiredPlan = paywallPlanCode(kFeatureRequiredPlan[featureCode]);
    final theme = themeForPlan(requiredPlan);
    final planLabel = requiredPlan[0].toUpperCase() + requiredPlan.substring(1);

    return Stack(children: [
      // The real screen, visible underneath only as a faint hint of
      // colour/shape — not a see-through preview. A properly locked
      // screen should read as solid and closed off, not like a light
      // tint over live content.
      AbsorbPointer(
        absorbing: true,
        child: Opacity(opacity: 0.12, child: child),
      ),
      Positioned.fill(child: Container(color: Colors.black.withOpacity(0.88))),
      // Explicit close button — the real screen underneath is
      // AbsorbPointer'd, so its own back button (if it has one) can't be
      // reached either. Without this there was no way off this screen
      // except the "View Plans" card, which goes forward, not back.
      Positioned(
        top: 16, left: 16,
        child: SafeArea(
          child: GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            child: Container(
              width: 40, height: 40,
              decoration: BoxDecoration(color: Colors.white.withOpacity(0.15), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
            ),
          ),
        ),
      ),
      Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: GestureDetector(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => PaywallScreen(requiredPlan: requiredPlan, featureLabel: featureLabel))),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 36),
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 24, offset: const Offset(0, 8))],
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 56, height: 56,
                decoration: BoxDecoration(color: theme.base.withOpacity(0.15), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Icon(Icons.lock_rounded, color: theme.base, size: 28),
              ),
              const SizedBox(height: 12),
              TX(featureLabel, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Color(0xFF1B1B1B), fontFamily: 'sans-serif', decoration: TextDecoration.none)),
              const SizedBox(height: 4),
              TX('Available on $planLabel', textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600, fontFamily: 'sans-serif', decoration: TextDecoration.none)),
              const SizedBox(height: 16),
              featureBenefitsList(featureCode, theme),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(color: theme.base, borderRadius: BorderRadius.circular(12)),
                child: const TX('View Plans', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13, fontFamily: 'sans-serif', decoration: TextDecoration.none)),
              ),
            ]),
          ),
        ),
        ),
      ),
    ]);
  }
}
