import 'package:flutter/material.dart';
import 'subscription_service.dart';
import '../widgets/subscription/upgrade_bottom_sheet.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  FEATURE GATE
//
//  The one call every locked-feature entry point in the app should make
//  before proceeding:
//
//    final unlocked = await requireFeature(context, 'ai_chatbot');
//    if (!unlocked) return;
//    // ... open the feature as normal ...
//
//  Fast path: if SubscriptionService's cache already says this feature is
//  active, this returns true immediately with no network call, no sheet.
//
//  Otherwise: Locked → UpgradeBottomSheet → (tap Unlock) → PaywallScreen.
//  One reusable gate for every feature, matching the architecture below —
//  no bespoke lock screen needed per feature.
//
//    Flutter
//       │
//       ├── cached feature status
//       │
//       ▼
//    active ──────► proceed
//       │
//    locked
//       │
//       ▼
//   UpgradeBottomSheet
//       │
//       ▼
//   PaywallScreen → create-order → Razorpay → verify → GET /me/
//       │
//       ▼
//   Feature ACTIVE
// ═══════════════════════════════════════════════════════════════════════════

Future<bool> requireFeature(
  BuildContext context,
  String featureCode, {
  String? featureLabel,
}) async {
  if (SubscriptionService.isFeatureActive(featureCode)) return true;

  final requiredPlan = paywallPlanCode(kFeatureRequiredPlan[featureCode]);

  if (!context.mounted) return false;
  final result = await showUpgradeBottomSheet(
    context,
    featureCode: featureCode,
    requiredPlan: requiredPlan,
    featureLabelOverride: featureLabel,
  );

  // The bottom sheet / paywall reports "true" once the payment flow
  // completed (verify succeeded, /me/ was fetched). But per spec, the UI
  // is only ever allowed to actually unlock a feature when /me/'s own
  // response says that specific feature is "active" — the payment
  // succeeding for *a* plan isn't automatically proof that *this*
  // feature is on it. This is the final, authoritative gate: it reads
  // whatever fetchMe() just cached, for this exact feature code, rather
  // than trusting the payment flow's own "it went fine" signal.
  if (!result) return false;
  return SubscriptionService.isFeatureActive(featureCode);
}
