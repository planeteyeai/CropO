import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import '../constants/app_constants.dart' show AppColors;
import '../services/subscription_service.dart';
import '../widgets/subscription/farm_report_checkout.dart';
import '../widgets/tx.dart';
import 'paywall_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  MY FEATURES SCREEN
//
//  "What's unlocked" at a glance — active features grouped by category up
//  top, everything still locked below with a single upgrade CTA. Reads
//  entirely from SubscriptionService's cache (warmed from GET /me/), so
//  it always reflects the real backend state, never a hardcoded list.
// ═══════════════════════════════════════════════════════════════════════════

class MyFeaturesScreen extends StatefulWidget {
  const MyFeaturesScreen({super.key});

  @override
  State<MyFeaturesScreen> createState() => _MyFeaturesScreenState();
}

class _MyFeaturesScreenState extends State<MyFeaturesScreen> {
  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'My Features');
  }

  @override
  Widget build(BuildContext context) {
    final plan = SubscriptionService.cachedPlan;
    final active = <String>[];
    final locked = <String>[];
    for (final category in kFeatureCategories) {
      for (final f in category.features) {
        (SubscriptionService.isFeatureActive(f) ? active : locked).add(f);
      }
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        title: const TX('My Features'),
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (plan != null)
          Container(
            padding: const EdgeInsets.all(16),
            margin: const EdgeInsets.only(bottom: 20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: plan.code == 'premium'
                    ? [const Color(0xFFB8860B), const Color(0xFF7A5A00)]
                    : [AppColors.primary, const Color(0xFF1B5E20)],
                begin: Alignment.topLeft, end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(children: [
              TX(plan.code == 'premium' ? '👑' : plan.isFree ? '🌱' : '⭐',
                  style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TX(plan.name.toUpperCase(),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
                  if (plan.endsAt != null)
                    TX('Active until ${_formatDate(plan.endsAt!)}',
                        style: TextStyle(color: Colors.white.withOpacity(0.85), fontSize: 12)),
                ]),
              ),
            ]),
          ),

        if (active.isNotEmpty) ...[
          const TX('✓ ACTIVE', style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w900, color: AppColors.primary, letterSpacing: 1.2)),
          const SizedBox(height: 10),
          ...active.map((f) => _featureTile(context, f, active: true)),
          const SizedBox(height: 12),
          const Divider(),
          const SizedBox(height: 12),
        ],

        if (locked.isNotEmpty) ...[
          const TX('🔒 LOCKED', style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w900, color: AppColors.textLight, letterSpacing: 1.2)),
          const SizedBox(height: 10),
          ...locked.map((f) => _featureTile(context, f, active: false)),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const PaywallScreen())),
              child: const TX('Upgrade to unlock more', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _featureTile(BuildContext context, String featureCode, {required bool active}) {
    final isReport = featureCode == 'farm_report' || featureCode == 'farm_report_limited';
    return GestureDetector(
      onTap: isReport ? () => startFarmReportFlow(context) : null,
      child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Row(children: [
        TX(featureEmoji(featureCode), style: const TextStyle(fontSize: 18)),
        const SizedBox(width: 12),
        Expanded(
          child: TX(featureLabel(featureCode), style: TextStyle(
              fontSize: 13.5, fontWeight: FontWeight.w700,
              color: active ? AppColors.textDark : AppColors.textLight)),
        ),
        Icon(active ? Icons.check_circle_rounded : Icons.lock_outline_rounded,
            size: 18, color: active ? AppColors.primary : Colors.grey.shade400),
      ]),
    ),
    );
  }

  String _formatDate(DateTime d) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }
}
