import 'package:flutter/material.dart';
import '../../constants/app_constants.dart' show AppColors;
import '../../services/subscription_service.dart';
import '../tx.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  CURRENT PLAN CARD
//
//  Everything here comes from GET /me/ (via SubscriptionService.cachedPlan)
//  — plan name, price, billing cycle, and the renewal countdown computed
//  from the real starts_at/ends_at the backend sends. Nothing here is
//  hardcoded; a farmer on an annual Premium plan sees that, a farmer on
//  Free sees a plain "explore plans" nudge instead of a fake countdown.
// ═══════════════════════════════════════════════════════════════════════════

class CurrentPlanCard extends StatelessWidget {
  final VoidCallback onTapManage;
  const CurrentPlanCard({super.key, required this.onTapManage});

  @override
  Widget build(BuildContext context) {
    final plan = SubscriptionService.cachedPlan;

    if (plan == null || plan.isFree) {
      return _buildFreeCard();
    }
    return _buildActiveCard(plan);
  }

  Widget _buildFreeCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFF4A7C2E), Color(0xFF2E5A1C)],
            begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const TX("🌱 You're using Cropo Free",
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
        const SizedBox(height: 6),
        const TX('5 essential tools available',
            style: TextStyle(color: Colors.white70, fontSize: 12.5)),
        const SizedBox(height: 14),
        const TX('Unlock 5+ farming tools with Basic',
            style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
      ]),
    );
  }

  Widget _buildActiveCard(ActivePlanStatus plan) {
    final days = plan.daysRemaining;
    final showsCountdown = days != null && plan.billing != 'none';

    // A conservative total-cycle length for the progress bar — 30 days
    // for monthly, 365 for annual. This is a visual approximation (the
    // real basis is startsAt→endsAt), not a claim of exact cycle length.
    double? progress;
    if (showsCountdown && plan.startsAt != null && plan.endsAt != null) {
      final total = plan.endsAt!.difference(plan.startsAt!).inHours;
      final elapsed = DateTime.now().difference(plan.startsAt!).inHours;
      if (total > 0) progress = (elapsed / total).clamp(0.0, 1.0).toDouble();
    }

    final urgency = days == null ? null : days <= 1 ? 3 : days <= 3 ? 2 : days <= 7 ? 1 : 0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: plan.code == 'premium'
              ? [const Color(0xFFB8860B), const Color(0xFF7A5A00)]
              : [AppColors.primary, const Color(0xFF1B5E20)],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          TX(plan.code == 'premium' ? '👑' : '⭐', style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 6),
          TX(plan.name.toUpperCase(),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: Colors.white.withOpacity(0.2), borderRadius: BorderRadius.circular(8)),
            child: const TX('Active', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
          ),
        ]),
        const SizedBox(height: 12),
        if (showsCountdown) ...[
          if (urgency != null && urgency > 0)
            _expiryBanner(days, urgency)
          else
            TX('Renews in $days ${days == 1 ? 'day' : 'days'}',
                style: TextStyle(color: Colors.white.withOpacity(0.9), fontSize: 12.5)),
          const SizedBox(height: 10),
          if (progress != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: Colors.white.withOpacity(0.2),
                valueColor: AlwaysStoppedAnimation(
                    urgency != null && urgency >= 2 ? Colors.orangeAccent : Colors.white),
              ),
            ),
          const SizedBox(height: 12),
        ],
        GestureDetector(
          onTap: onTapManage,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(color: Colors.white.withOpacity(0.15), borderRadius: BorderRadius.circular(12)),
            alignment: Alignment.center,
            child: TX(
              urgency != null && urgency > 0 ? 'Renew ${plan.name}' : 'Manage Subscription',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _expiryBanner(int days, int urgency) {
    final text = days == 0
        ? 'Your plan has expired — renew to restore access'
        : days == 1
            ? '🔔 Expires tomorrow — renew today to keep your tools'
            : days <= 3
                ? '⚠️ Expires in $days days — renew to keep AI farming tools active'
                : '⏰ Expires in $days days';
    return TX(text, style: TextStyle(
        color: urgency >= 2 ? Colors.orangeAccent.shade100 : Colors.white.withOpacity(0.9),
        fontSize: 12.5, fontWeight: urgency >= 2 ? FontWeight.w800 : FontWeight.w500));
  }
}
