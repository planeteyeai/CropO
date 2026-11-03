import 'package:flutter/material.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../constants/app_constants.dart' show AppColors;
import '../../screens/paywall_screen.dart';
import '../../services/api_service.dart';
import '../../services/subscription_service.dart';
import '../tx.dart';

/// Workflow B: generate first. ₹5 Razorpay only when the API says
/// `pay_per_use_available`. 403 opens Premium paywall. Never mixes with
/// `/api/subscriptions/verify/`.
Future<void> startFarmReportFlow(BuildContext context, {int rangeMonths = 1}) async {
  try {
    final report = await SubscriptionService.generateFarmReport(rangeMonths: rangeMonths);
    if (!context.mounted) return;
    _showReportDialog(context, report);
  } on ReportQuotaExceededException catch (e) {
    if (!context.mounted) return;
    if (!e.payPerUseAvailable) {
      final when = e.periodResetsAt;
      final wait = when == null
          ? 'Next free report is not available yet.'
          : 'Next free report after ${formatOfferIstDate(when)}.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(wait)));
      return;
    }
    final rupees = (e.pricePaise / 100).toStringAsFixed(0);
    final pay = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const TX('Extra farm report'),
        content: TX('Your free report slot is used. Pay ₹$rupees for one extra report? This does not change your plan.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const TX('Not now')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: TX('Pay ₹$rupees')),
        ],
      ),
    );
    if (pay != true || !context.mounted) return;
    final paid = await Navigator.of(context).push<Map<String, dynamic>>(MaterialPageRoute(
      builder: (_) => FarmReportCheckoutScreen(
        rangeMonths: rangeMonths,
        pricePaise: e.pricePaise,
      ),
    ));
    if (paid != null && context.mounted) _showReportDialog(context, paid);
  } on SubscriptionApiException catch (e) {
    if (!context.mounted) return;
    if (e.statusCode == 401) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please log in again to generate a report.')),
      );
      return;
    }
    if (e.statusCode == 403) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const PaywallScreen(
          requiredPlan: 'premium',
          featureLabel: 'Farm Report',
        ),
      ));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(e.toString())),
    );
  }
}

void _showReportDialog(BuildContext context, Map<String, dynamic> report) {
  final summary = report['summary']?.toString() ?? 'Farm report generated.';
  final source = report['source']?.toString() ?? '';
  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const TX('Farm report'),
      content: TX(source.isEmpty ? summary : '$summary\n\nSource: $source'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const TX('OK')),
      ],
    ),
  );
}

class FarmReportCheckoutScreen extends StatefulWidget {
  final int rangeMonths;
  final int pricePaise;
  const FarmReportCheckoutScreen({
    super.key,
    required this.rangeMonths,
    required this.pricePaise,
  });

  @override
  State<FarmReportCheckoutScreen> createState() => _FarmReportCheckoutScreenState();
}

class _FarmReportCheckoutScreenState extends State<FarmReportCheckoutScreen> {
  late final Razorpay _razorpay;
  bool _busy = true;
  String? _error;
  PaymentSuccessResponse? _lastSuccess;
  SubscriptionOrder? _order;

  @override
  void initState() {
    super.initState();
    _razorpay = Razorpay();
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _onSuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _onError);
    _start();
  }

  @override
  void dispose() {
    _razorpay.clear();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() { _busy = true; _error = null; });
    try {
      final order = await SubscriptionService.createFarmReportOrder();
      _order = order;
      var phone = '';
      var email = '';
      try {
        final prefs = await SharedPreferences.getInstance();
        phone = prefs.getString('phone_number') ?? '';
      } catch (_) {}
      try {
        final profile = await ApiService.getFarmerProfile();
        phone = (profile?['phone_number'] ?? profile?['phone'] ?? phone)?.toString() ?? phone;
        email = profile?['email']?.toString() ?? '';
      } catch (_) {}
      if (!mounted) return;
      _razorpay.open({
        'key': order.razorpayKeyId,
        'amount': order.amountPaise,
        'currency': order.currency,
        'name': 'Cropo',
        'description': 'Extra farm report',
        'order_id': order.razorpayOrderId,
        'prefill': {'contact': phone, 'email': email},
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is SubscriptionApiException ? e.message : 'Could not start payment. Try again.';
      });
    }
  }

  void _onSuccess(PaymentSuccessResponse response) {
    _lastSuccess = response;
    _verify(response);
  }

  Future<void> _verify(PaymentSuccessResponse response) async {
    setState(() { _busy = true; _error = null; });
    try {
      final report = await SubscriptionService.verifyAndGenerateFarmReport(
        razorpayOrderId: response.orderId ?? _order?.razorpayOrderId ?? '',
        razorpayPaymentId: response.paymentId ?? '',
        razorpaySignature: response.signature ?? '',
        rangeMonths: widget.rangeMonths,
      );
      if (!mounted) return;
      Navigator.of(context).pop(report);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is SubscriptionApiException
            ? e.message
            : 'Payment received, unlocking failed. Retry';
      });
    }
  }

  void _onError(PaymentFailureResponse response) {
    if (response.code == Razorpay.PAYMENT_CANCELLED) {
      if (mounted) Navigator.of(context).pop(false);
      return;
    }
    setState(() {
      _busy = false;
      _error = response.message ?? 'Payment failed. Please try again.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final rupees = (widget.pricePaise / 100).toStringAsFixed(0);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        title: const TX('Extra farm report'),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_busy) const CircularProgressIndicator(color: AppColors.primary),
            if (_busy) const SizedBox(height: 16),
            TX(_busy ? 'Opening Razorpay…' : '₹$rupees extra report',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            if (_error != null) ...[
              const SizedBox(height: 16),
              TX(_error!, textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.orange)),
              const SizedBox(height: 12),
              if (_lastSuccess != null)
                ElevatedButton(
                  onPressed: () => _verify(_lastSuccess!),
                  child: const TX('Retry verification'),
                )
              else
                ElevatedButton(onPressed: _start, child: const TX('Try again')),
            ],
          ]),
        ),
      ),
    );
  }
}
