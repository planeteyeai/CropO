import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../constants/app_constants.dart' show AppColors;
import '../services/subscription_service.dart';
import '../services/analytics_service.dart';
import '../widgets/subscription/current_plan_card.dart';
import '../widgets/subscription/plan_celebration_overlay.dart';
import 'my_features_screen.dart';
import '../widgets/tx.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  PAYWALL SCREEN
//
//  Full plan-selection + Razorpay checkout + verification flow, per the
//  Cropo Payment backend guide. Razorpay LIVE mode — real money moves.
//  There is no test-card path here; a real UPI handle or card is needed
//  to actually complete a payment.
//
//  Flow this screen implements end-to-end:
//    tap Pay → confirm real-money dialog → POST /create-order/ →
//    open Razorpay Checkout → on SDK success → POST /verify/ →
//    GET /me/ → pop(true)
//
//  A feature is only ever unlocked once /verify/ succeeds — never from
//  the Razorpay SDK's own success callback alone, since that only means
//  the payment sheet closed without error, not that the backend has
//  actually validated and activated anything. Prices are never
//  hardcoded here — every ₹ shown comes straight from GET /plans/, and
//  the exact paise amount charged comes straight from POST
//  /create-order/'s response, so a backend-side price change (e.g. a
//  discounted ₹1 Standard for testing) is reflected automatically.
// ═══════════════════════════════════════════════════════════════════════════

enum _Billing { monthly, annual }

class PaywallScreen extends StatefulWidget {
  /// Which plan to pre-select/highlight, e.g. from a locked feature's
  /// required_plan. Null shows the full list with nothing pre-selected.
  final String? requiredPlan;
  /// Human-readable name of the feature that triggered this paywall, if
  /// any — shown as a short "why am I here" line at the top.
  final String? featureLabel;

  const PaywallScreen({super.key, this.requiredPlan, this.featureLabel});

  @override
  State<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends State<PaywallScreen> {
  late final Razorpay _razorpay;
  _Billing _billing = _Billing.monthly;

  bool _loadingPlans = true;
  String? _loadError;
  List<SubscriptionPlan> _plans = [];

  bool _paying = false;
  String? _payingPlanCode;
  String? _verifyError;
  // 1 = creating order, 2 = opening Razorpay, 3 = verifying, 4 = success —
  // drives the step-by-step processing overlay rather than a bare spinner.
  int _paymentStep = 0;
  String? _successPlanName;
  List<String> _lastUnlocked = [];

  // Cached so "Retry" can re-call /verify/ with the exact same 3 Razorpay
  // fields without re-opening the checkout sheet, per the guide's "payment
  // received, unlocking failed" flow.
  PaymentSuccessResponse? _lastSuccessResponse;
  String? _lastPlanCode;
  String? _lastBilling;

  // Which plan cards are expanded to show their full feature list —
  // collapsed by default, showing just a short preview.
  final Set<String> _expandedPlans = {};

  @override
  void initState() {
    super.initState();
    // Track paywall screen view
    AnalyticsService.logScreenView(screenName: 'paywall');
    AnalyticsService.logFeatureOpen(featureName: 'subscription');
    
    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onPaymentSuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _onPaymentError);
    _razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, _onExternalWallet);
    _loadPlans();
  }

  @override
  void dispose() {
    _razorpay.clear();
    super.dispose();
  }

  Future<void> _loadPlans() async {
    setState(() { _loadingPlans = true; _loadError = null; });
    try {
      final plans = await SubscriptionService.fetchPlans();
      if (!mounted) return;
      setState(() { _plans = plans; _loadingPlans = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e is SubscriptionApiException ? e.message : 'Could not load plans.';
        _loadingPlans = false;
      });
    }
  }

  Future<void> _startPayment(SubscriptionPlan plan) async {
    // The backend now starts trials automatically — never purchased via
    // Razorpay, so this only ever handles real Basic/Standard/Premium
    // subscriptions. plan_code should never be "trial" here; guard it
    // rather than silently allow a call the backend no longer supports.
    assert(!plan.isTrial, 'Trial is backend-started automatically — never call _startPayment for it.');
    final billingStr = _billing == _Billing.monthly ? 'monthly' : 'annual';
    final price = _billing == _Billing.monthly ? plan.priceMonthly : plan.priceAnnual;

    // Live mode — real money. Confirm before even creating the order,
    // since unlike test mode there's no safety net if someone taps Pay
    // by accident.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const TX('Confirm payment'),
        content: TX(
          'This charges ₹${price.toStringAsFixed(0)} for ${plan.name} ($billingStr) via '
          'Razorpay — real money, live mode. Continue?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const TX('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const TX('Pay now'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      debugPrint('[Paywall] Payment confirmation dialog dismissed/cancelled — stopping here.');
      return;
    }
    if (!mounted) return;

    setState(() { _paying = true; _payingPlanCode = plan.code; _verifyError = null; _paymentStep = 1; });
    try {
      debugPrint('[Paywall] Step 1/4 — calling POST /create-order/ for plan=${plan.code} billing=$billingStr');
      final order = await SubscriptionService.createOrder(
        planCode: plan.code,
        billing: billingStr,
      );
      _lastPlanCode = order.planCode;
      _lastBilling = order.billing;
      debugPrint('[Paywall] Step 1/4 OK — order_id=${order.razorpayOrderId} '
          'key_id=${order.razorpayKeyId} amount=${order.amountPaise} '
          'cached plan_code=$_lastPlanCode billing=$_lastBilling');
      if (!mounted) return;
      setState(() => _paymentStep = 2);

      final options = {
        // Always the live key_id the backend just handed back for this
        // order — never a hardcoded rzp_test_/rzp_live_ string here.
        'key': order.razorpayKeyId,
        'amount': order.amountPaise,
        'currency': order.currency,
        'name': 'Cropo',
        'description': '${plan.name} $billingStr',
        'order_id': order.razorpayOrderId,
        'prefill': const {
          'contact': '',
          'email': '',
        },
      };
      debugPrint('[Paywall] Step 2/4 — opening Razorpay checkout with options: $options');
      _razorpay.open(options);
      debugPrint('[Paywall] Step 2/4 — _razorpay.open() returned (this only means the native '
          'checkout UI was launched — it does NOT mean payment succeeded yet; watch for '
          'either "[Paywall] onPaymentSuccess" or "[Paywall] onPaymentError" next).');
    } catch (e, st) {
      debugPrint('[Paywall] Step 1/4 FAILED before Razorpay ever opened: $e\n$st');
      if (!mounted) return;
      setState(() {
        _paying = false;
        _payingPlanCode = null;
        _paymentStep = 0;
      });
      _showSnack(e is SubscriptionApiException ? e.message : 'Could not start payment. Try again.');
    }
  }

  void _onPaymentSuccess(PaymentSuccessResponse response) {
    debugPrint('[Paywall] onPaymentSuccess FIRED — order_id=${response.orderId} '
        'payment_id=${response.paymentId} '
        'signature_present=${response.signature != null && response.signature!.isNotEmpty}');
    _lastSuccessResponse = response;
    _verifyAndUnlock(response);
  }

  Future<void> _verifyAndUnlock(PaymentSuccessResponse response) async {
    if (_lastPlanCode == null || _lastBilling == null) {
      // This used to be a silent no-op — if this ever actually fires, it
      // means Razorpay's success callback landed on a PaywallScreen
      // instance that never went through _startPayment first (e.g. the
      // widget was rebuilt/hot-reloaded mid-checkout, or somehow a stale
      // Razorpay instance's listener fired against a fresh screen
      // instance). Surfacing this is exactly the "not hitting /verify/"
      // symptom — previously it would fail with zero indication why.
      debugPrint('[Paywall] onPaymentSuccess fired but _lastPlanCode/_lastBilling are null '
          '(plan=$_lastPlanCode billing=$_lastBilling) — cannot call /verify/ without them. '
          'This state should be unreachable via the normal Pay button flow.');
      if (mounted) {
        setState(() {
          _paying = false;
          _paymentStep = 0;
          _verifyError = "Payment succeeded but this screen lost track of which plan you were "
              "buying — please contact support with payment ID ${response.paymentId ?? 'unknown'}.";
        });
      }
      return;
    }
    debugPrint('[Paywall] Step 3/4 — calling POST /verify/ with order_id=${response.orderId} '
        'payment_id=${response.paymentId} plan_code=$_lastPlanCode billing=$_lastBilling');
    setState(() { _paying = true; _verifyError = null; _paymentStep = 3; });
    try {
      final unlocked = await SubscriptionService.verify(
        razorpayOrderId: response.orderId ?? '',
        razorpayPaymentId: response.paymentId ?? '',
        razorpaySignature: response.signature ?? '',
        planCode: _lastPlanCode!,
        billing: _lastBilling!,
      );
      debugPrint('[Paywall] Step 3/4 OK — /verify/ succeeded, unlocked_features=$unlocked');
      
      // Track successful subscription start
      final plan = _plans.firstWhere(
        (p) => p.code == _lastPlanCode,
        orElse: () => SubscriptionPlan(code: _lastPlanCode!, name: _lastPlanCode!,
            priceMonthly: 0, priceAnnual: 0, currency: 'INR', features: const []),
      );
      
      await AnalyticsService.logSubscriptionStart(
        planName: plan.name,
        value: (_lastBilling == 'monthly' ? plan.priceMonthly : plan.priceAnnual).toDouble(),
        duration: _lastBilling ?? 'monthly',
      );
      
      await AnalyticsService.logPurchase(
        transactionId: response.paymentId ?? 'unknown',
        value: (_lastBilling == 'monthly' ? plan.priceMonthly : plan.priceAnnual).toDouble(),
        items: [{
          'item_id': plan.code,
          'item_name': plan.name,
          'quantity': 1,
          'price': (_lastBilling == 'monthly' ? plan.priceMonthly : plan.priceAnnual).toDouble(),
        }],
      );
      
      // Per the guide: re-fetch /me/ after verify rather than trusting
      // unlocked_features alone as the final word.
      debugPrint('[Paywall] Step 4/4 — calling GET /me/');
      await SubscriptionService.fetchMe();
      debugPrint('[Paywall] Step 4/4 OK — cachedFeatures now: ${SubscriptionService.cachedFeatures}');
      if (!mounted) return;
      final planName = _plans.firstWhere(
        (p) => p.code == _lastPlanCode,
        orElse: () => SubscriptionPlan(code: _lastPlanCode!, name: _lastPlanCode!,
            priceMonthly: 0, priceAnnual: 0, currency: 'INR', features: const []),
      ).name;
      setState(() { _paymentStep = 4; _successPlanName = planName; _lastUnlocked = unlocked; });
      // The celebration overlay itself now handles dismissal (its "Start
      // Exploring" button), rather than auto-popping on a timer — a
      // congratulations moment the farmer has to actually notice and act
      // on, not one that vanishes if they glance away for two seconds.
    } catch (e, st) {
      debugPrint('[Paywall] Step 3/4 or 4/4 FAILED: $e\n$st');
      if (!mounted) return;
      setState(() {
        _paying = false;
        _paymentStep = 0;
        _verifyError = e is SubscriptionApiException
            ? e.message
            : 'Payment received, unlocking failed.';
      });
    }
  }

  void _onPaymentError(PaymentFailureResponse response) {
    debugPrint('[Paywall] onPaymentError FIRED — code=${response.code} message=${response.message}');
    
    // Track payment failure
    AnalyticsService.logFeatureError(
      featureName: 'subscription_payment',
      errorType: 'payment_failed',
      errorMessage: 'Razorpay error: ${response.code} - ${response.message}',
    );
    
    setState(() { _paying = false; _payingPlanCode = null; _paymentStep = 0; });
    // Razorpay's own SDK error code 2 is a user-initiated cancel. The
    // backend guide says a cancel should leave the feature locked with
    // no state change — which this does (nothing was verified, nothing
    // unlocks) — but a silent screen with zero feedback reads as broken
    // rather than "nothing happened", so a brief passive snackbar closes
    // that gap without contradicting the "do nothing" rule.
    if (response.code == Razorpay.PAYMENT_CANCELLED) {
      _showSnack('Payment cancelled — no changes were made to your subscription.');
      return;
    }
    _showSnack(response.message?.isNotEmpty == true
        ? response.message!
        : 'Payment failed. Please try again.');
  }

  void _onExternalWallet(ExternalWalletResponse response) {
    _showSnack('Opening ${response.walletName ?? 'wallet'}…');
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        title: const TX('Upgrade Plan'),
        actions: [
          IconButton(
            icon: const Icon(Icons.checklist_rounded),
            tooltip: 'My Features',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const MyFeaturesScreen())),
          ),
        ],
      ),
      body: Stack(children: [
        _loadingPlans
            ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
            : _loadError != null
                ? _buildError()
                : _buildBody(),
        // Processing (steps 1-3) gets the plain dark-card overlay; step 4
        // (success) swaps to the full celebration overlay instead — a
        // confetti "Welcome to {Plan}!" moment doesn't belong squeezed
        // inside the same small white processing card.
        if (_paying && _paymentStep != 4) _buildProcessingOverlay(),
        if (_paymentStep == 4)
          PlanCelebrationOverlay(
            planCode: _lastPlanCode ?? 'free',
            planName: _successPlanName ?? 'your new plan',
            unlockedFeatures: _lastUnlocked,
            onDismiss: () => Navigator.of(context).pop(true),
          ),
      ]),
    );
  }

  Widget _buildProcessingOverlay() {
    return Positioned.fill(
      child: Container(
        color: Colors.black.withOpacity(0.55),
        alignment: Alignment.center,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 40),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
          child: _processingSteps(),
        ),
      ),
    );
  }

  Widget _processingSteps() {
    const steps = ['Creating secure order', 'Opening Razorpay', 'Verifying payment'];
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < steps.length; i++)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            _stepIcon(i + 1),
            const SizedBox(width: 12),
            Expanded(child: TX(steps[i], style: TextStyle(
                fontSize: 13.5,
                fontWeight: _paymentStep == i + 1 ? FontWeight.w800 : FontWeight.w500,
                color: _paymentStep >= i + 1 ? AppColors.textDark : AppColors.textLight))),
          ]),
        ),
    ]);
  }

  Widget _stepIcon(int step) {
    if (_paymentStep > step) {
      return const Icon(Icons.check_circle_rounded, color: AppColors.primary, size: 20);
    }
    if (_paymentStep == step) {
      return const SizedBox(width: 20, height: 20,
          child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.primary));
    }
    return Icon(Icons.circle_outlined, color: Colors.grey.shade300, size: 20);
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.wifi_off_rounded, size: 40, color: AppColors.textLight),
          const SizedBox(height: 12),
          TX(_loadError!, textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textMedium)),
          const SizedBox(height: 16),
          ElevatedButton(onPressed: _loadPlans, child: const TX('Retry')),
        ]),
      ),
    );
  }

  /// Informational only — the trial is started automatically by the
  /// backend, never purchased here. This just tells the farmer they're
  /// inside that free window and when it ends; no button, nothing to
  /// buy. Only ever shown while trial.is_trial_active is true.
  Widget _buildTrialBanner() {
    final expiresAt = SubscriptionService.cachedTrial?.trialExpiresAt;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFFFF7043), Color(0xFFFFA726)],
            begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [BoxShadow(color: Colors.orange.withOpacity(0.3), blurRadius: 16, offset: const Offset(0, 6))],
      ),
      child: Row(children: [
        const TX('⚡', style: TextStyle(fontSize: 22)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const TX('You\'re on your free trial',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Colors.white)),
            if (expiresAt != null)
              TX('Full access ends ${expiresAt.day}/${expiresAt.month}/${expiresAt.year}',
                  style: TextStyle(fontSize: 12.5, color: Colors.white.withOpacity(0.9))),
          ]),
        ),
      ]),
    );
  }

  Widget _buildBody() {
    return ListView(padding: const EdgeInsets.all(16), children: [
      CurrentPlanCard(onTapManage: () {}),
      const SizedBox(height: 16),

      if (SubscriptionService.cachedTrial?.isTrialActive == true)
        _buildTrialBanner(),

      if (widget.featureLabel != null)
        Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: AppColors.greenLight, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            const Icon(Icons.lock_outline_rounded, color: AppColors.primary, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: TX('${widget.featureLabel} needs a paid plan to unlock.',
                  style: const TextStyle(fontSize: 13, color: AppColors.textMedium)),
            ),
          ]),
        ),

      // ── Monthly / Annual toggle ───────────────────────────────────
      Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.borderLight)),
        child: Row(children: [
          Expanded(child: _billingTab('Monthly', _Billing.monthly)),
          Expanded(child: _billingTab('Annual', _Billing.annual, showSaveBadge: true)),
        ]),
      ),
      const SizedBox(height: 16),

      if (_verifyError != null)
        Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: Colors.orange.withOpacity(0.10), borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX('Payment received, unlocking failed.',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.orange.shade800)),
            const SizedBox(height: 4),
            TX(_verifyError!, style: TextStyle(fontSize: 12.5, color: Colors.orange.shade800)),
            const SizedBox(height: 10),
            ElevatedButton(
              onPressed: _lastSuccessResponse != null
                  ? () => _verifyAndUnlock(_lastSuccessResponse!)
                  : null,
              child: const TX('Retry verification'),
            ),
          ]),
        ),

      // Free and Trial each already have their own dedicated moment
      // elsewhere (Free is the account's default state, Trial gets its
      // own card above when eligible) — this comparison list is
      // specifically the three paid plans a farmer is actually choosing
      // between.
      for (final plan in _plans.where((p) => !p.isFree && !p.isTrial)) _buildPlanCard(plan),

      const SizedBox(height: 12),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.info_outline_rounded, size: 14, color: AppColors.textLight),
        const SizedBox(width: 6),
        const Expanded(
          child: TX(
            'Live payments — this charges a real UPI handle or card via Razorpay. '
            'There is no test-card mode here.',
            style: TextStyle(fontSize: 11, color: AppColors.textLight),
          ),
        ),
      ]),
    ]);
  }

  Widget _billingTab(String label, _Billing b, {bool showSaveBadge = false}) {
    final selected = _billing == b;
    return GestureDetector(
      onTap: () => setState(() => _billing = b),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          TX(label, style: TextStyle(
              fontWeight: FontWeight.w800, fontSize: 13,
              color: selected ? Colors.white : AppColors.textMedium)),
          if (showSaveBadge) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: selected ? Colors.white.withOpacity(0.25) : Colors.green.withOpacity(0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: TX('Save ~16%', style: TextStyle(
                  fontSize: 9.5, fontWeight: FontWeight.w800,
                  color: selected ? Colors.white : Colors.green.shade700)),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _buildPlanCard(SubscriptionPlan plan) {
    final isFree = plan.code == 'free';
    final isPremium = plan.code == 'premium';
    final isMostPopular = plan.code == 'standard';
    final price = _billing == _Billing.monthly ? plan.priceMonthly : plan.priceAnnual;
    final isRecommended = widget.requiredPlan != null && widget.requiredPlan == plan.code;
    final isPayingThis = _paying && _payingPlanCode == plan.code;
    final alreadyOnThis = SubscriptionService.cachedPlan?.code == plan.code;
    final isExpanded = _expandedPlans.contains(plan.code);
    // Every plan gets its own pastel identity — Free (mint), Basic (sky),
    // Standard (amber), Premium (violet) — rather than four visually
    // identical white cards with just a border-color difference.
    final theme = themeForPlan(plan.code);

    return GestureDetector(
      // The whole card toggles expand/collapse now, not just the small
      // feature-chip row — tapping anywhere on a plan (title, price,
      // feature preview) opens it up. The Pay button below still claims
      // its own taps independently (Flutter resolves the more specific
      // inner widget first), so this doesn't interfere with actually
      // starting a purchase.
      onTap: () => setState(() {
        if (isExpanded) {
          _expandedPlans.remove(plan.code);
        } else {
          _expandedPlans.add(plan.code);
        }
      }),
      child: Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [Colors.white, theme.pastel],
            begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
            color: (isRecommended || isMostPopular || isPremium) ? theme.base : theme.base.withOpacity(0.35),
            width: isRecommended || isMostPopular || isPremium ? 1.8 : 1.2),
        boxShadow: [BoxShadow(color: theme.base.withOpacity(0.12), blurRadius: 14, offset: const Offset(0, 4))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (isPremium) const TX('👑 ', style: TextStyle(fontSize: 15)),
          Expanded(
            child: TX(isPremium ? '${plan.name} · Precision Farming' : plan.name,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: theme.deep)),
          ),
          if (isMostPopular)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                  color: theme.base.withOpacity(0.18), borderRadius: BorderRadius.circular(10)),
              child: TX('⭐ MOST POPULAR',
                  style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: theme.deep)),
            ),
          if (isRecommended && !isMostPopular)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                  color: theme.base.withOpacity(0.18), borderRadius: BorderRadius.circular(10)),
              child: TX('Recommended',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: theme.deep)),
            ),
        ]),
        const SizedBox(height: 4),
        TX(
          isFree ? 'Free' : '₹${price.toStringAsFixed(0)} / ${_billing == _Billing.monthly ? 'month' : 'year'}',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: theme.base),
        ),
        const SizedBox(height: 10),

        // Full feature list with per-feature lock state, based on the
        // farmer's ACTUAL current features (not just "this plan
        // includes it") — so a feature they already have from a lower
        // tier shows unlocked even inside a higher plan's card.
        isExpanded
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final f in plan.features) _featureRow(f, theme),
                  const SizedBox(height: 10),
                  _fitReasoningBlock(plan, theme),
                  const SizedBox(height: 4),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    TX('Show less', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700,
                        color: theme.deep.withOpacity(0.7))),
                    Icon(Icons.keyboard_arrow_up_rounded, size: 16, color: theme.deep.withOpacity(0.7)),
                  ]),
                ])
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 6, runSpacing: 6, children: plan.features.take(4).map((f) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(color: theme.base.withOpacity(0.12), borderRadius: BorderRadius.circular(8)),
                    child: TX('${featureEmoji(f)} ${featureLabel(f)}',
                        style: TextStyle(fontSize: 10.5, color: theme.deep)),
                  )).toList()),
                  const SizedBox(height: 4),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    TX(
                      plan.features.length > 4 ? '+${plan.features.length - 4} more · tap to see all' : 'tap to see all',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: theme.deep.withOpacity(0.7)),
                    ),
                    Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: theme.deep.withOpacity(0.7)),
                  ]),
                ]),

        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: alreadyOnThis ? AppColors.borderLight : theme.base,
              foregroundColor: alreadyOnThis ? AppColors.textLight : Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              elevation: alreadyOnThis ? 0 : 2,
            ),
            onPressed: (isFree || alreadyOnThis || _paying)
                ? null
                : () => _startPayment(plan),
            child: isPayingThis
                ? const SizedBox(width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : TX(
                    alreadyOnThis ? 'Current plan' : (isFree ? 'Free plan' : 'Pay ₹${price.toStringAsFixed(0)}'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
          ),
        ),
      ]),
    ),
    );
  }

  /// A short, editorial "who this plan actually fits" note — grounded in
  /// which real features each tier does and doesn't have, not a claim
  /// about this specific farmer's usage (the app doesn't track per-
  /// farmer usage patterns anywhere this screen could read from).
  Widget _fitReasoningBlock(SubscriptionPlan plan, PlanTheme theme) {
    String good = '';
    String notGood = '';
    if (plan.code == 'basic') {
      good = 'You mainly need the field essentials — irrigation tracking, field score, and market prices — without paying for AI features you may not use yet.';
      notGood = 'You rely on AI chatbot advice or need pest/disease scanning — those start on Standard.';
    } else if (plan.code == 'standard') {
      good = 'You want day-to-day AI help — the chatbot, pest & disease detection, NPK guidance — plus live prices and storage booking. The most complete plan for active, regular farm management.';
      notGood = 'You only check in occasionally and the basics are enough, or you specifically need CROPO CAM fruit counting and satellite pixel-layer maps — those are Premium-only.';
    } else if (plan.code == 'premium') {
      good = 'You want the full picture — CROPO CAM fruit counting, water/pest satellite layer maps, and 3D farm visualization — on top of everything in Standard. Best value on larger or higher-value plots where precision data pays for itself.';
      notGood = "You're managing a small plot casually — Standard likely covers what you need at a lower cost.";
    }
    if (good.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white.withOpacity(0.65), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.check_circle_rounded, size: 15, color: theme.base),
          const SizedBox(width: 6),
          TX('Perfect for you if', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: theme.deep)),
        ]),
        const SizedBox(height: 3),
        TX(good, style: const TextStyle(fontSize: 12, color: AppColors.textMedium, height: 1.35)),
        const SizedBox(height: 10),
        Row(children: [
          Icon(Icons.info_outline_rounded, size: 15, color: Colors.grey.shade500),
          const SizedBox(width: 6),
          TX('Maybe not if', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.grey.shade600)),
        ]),
        const SizedBox(height: 3),
        TX(notGood, style: TextStyle(fontSize: 12, color: Colors.grey.shade600, height: 1.35)),
      ]),
    );
  }

  Widget _featureRow(String featureCode, PlanTheme theme) {
    // Every feature passed here is, by definition, part of THIS plan's
    // own features list (see the caller in _buildPlanCard) — so it's
    // always something the plan provides, never something locked. The
    // previous isFeatureActive() check reflected the farmer's CURRENT
    // plan instead, which meant browsing a higher plan you don't have
    // yet showed every one of its own features with a lock icon —
    // confusing messaging for a card whose whole point is "here's what
    // this plan gives you".
    final description = featureDescription(featureCode);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TX(featureEmoji(featureCode), style: const TextStyle(fontSize: 16)),
        const SizedBox(width: 8),
        Icon(
          Icons.check_circle_rounded,
          size: 15,
          color: theme.base,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX(
              featureLabel(featureCode),
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.textDark,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: TX(description,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade500, height: 1.3)),
              ),
          ]),
        ),
      ]),
    );
  }
}
