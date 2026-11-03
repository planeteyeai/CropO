import 'package:flutter/material.dart';
import '../../constants/app_constants.dart' show AppColors;
import '../../services/subscription_service.dart';
import '../../screens/paywall_screen.dart';
import '../tx.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  UPGRADE BOTTOM SHEET
//
//  The reusable "why is this locked" moment — shown by requireFeature()
//  before ever pushing the full paywall screen. One component, used for
//  every locked feature in the app, rather than a bespoke lock screen
//  per feature.
// ═══════════════════════════════════════════════════════════════════════════

Future<bool> showUpgradeBottomSheet(
  BuildContext context, {
  required String featureCode,
  required String requiredPlan,
  String? featureLabelOverride,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _UpgradeSheetContent(
      featureCode: featureCode,
      requiredPlan: requiredPlan,
      featureLabelOverride: featureLabelOverride,
    ),
  );
  return result == true;
}

class _UpgradeSheetContent extends StatelessWidget {
  final String featureCode;
  final String requiredPlan;
  final String? featureLabelOverride;

  const _UpgradeSheetContent({
    required this.featureCode,
    required this.requiredPlan,
    this.featureLabelOverride,
  });

  @override
  Widget build(BuildContext context) {
    // Show a few sibling features from the same category as a preview
    // of "what else comes with this plan" — makes the upgrade feel like
    // unlocking a whole toolkit, not just the one button that was tapped.
    final category = kFeatureCategories.firstWhere(
      (c) => c.features.contains(featureCode),
      orElse: () => kFeatureCategories.last,
    );
    final siblingFeatures = category.features.where((f) => f != featureCode).take(4).toList();
    final planLabel = requiredPlan[0].toUpperCase() + requiredPlan.substring(1);

    return Container(
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + MediaQuery.of(context).padding.bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
        Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 18),
        Container(
          width: 56, height: 56,
          decoration: const BoxDecoration(color: AppColors.borderLight, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: TX(featureEmoji(featureCode), style: const TextStyle(fontSize: 26)),
        ),
        const SizedBox(height: 6),
        const Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.textLight),
        const SizedBox(height: 10),
        TX(featureLabelOverride ?? featureLabel(featureCode),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: AppColors.textDark)),
        const SizedBox(height: 16),
        if (siblingFeatures.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TX('With $planLabel you also get:',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textMedium)),
          ),
          const SizedBox(height: 8),
          ...siblingFeatures.map((f) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  TX(featureEmoji(f), style: const TextStyle(fontSize: 15)),
                  const SizedBox(width: 10),
                  Expanded(child: TX(featureLabel(f),
                      style: const TextStyle(fontSize: 13, color: AppColors.textDark))),
                  const Icon(Icons.check_circle_outline_rounded, size: 16, color: AppColors.primary),
                ]),
              )),
          const SizedBox(height: 18),
        ],
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: () async {
              final unlocked = await Navigator.of(context).push<bool>(MaterialPageRoute(
                builder: (_) => PaywallScreen(
                  requiredPlan: requiredPlan,
                  featureLabel: featureLabelOverride ?? featureLabel(featureCode),
                ),
              ));
              if (context.mounted) Navigator.of(context).pop(unlocked == true);
            },
            child: TX('Unlock $planLabel', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const TX('Maybe later', style: TextStyle(color: AppColors.textLight)),
        ),
      ]),
    );
  }
}
