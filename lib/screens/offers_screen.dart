import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import 'package:url_launcher/url_launcher.dart';
import '../utils/mixpanel_events.dart';
import '../services/subscription_service.dart';
import '../services/api_service.dart';
import '../widgets/tx.dart';
import 'paywall_screen.dart';

/// Offer cards and entitlement summary are driven by the backend.
/// Visibility comes only from GET /api/offers/ — never a client calendar
/// or bundled festival assets. When the promo row is gone, this screen
/// is normal trial / plans again.
class OffersScreen extends StatefulWidget {
  const OffersScreen({super.key});

  @override
  State<OffersScreen> createState() => _OffersScreenState();
}

class _OffersScreenState extends State<OffersScreen> {
  List<SubscriptionOffer> _offers = [];
  bool _loading = true;
  String? _error;
  bool _showPlans = false;
  bool _redeeming = false;
  bool _promoAlreadyRedeemed = false;

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Offers');
    final cached = SubscriptionService.cachedOffers;
    if (cached != null) {
      _offers = SubscriptionService.filterOffersForViewer(cached);
      _loading = false;
      _promoAlreadyRedeemed = SubscriptionService.hasRedeemedPromoOffer;
    }
    // Prefer local redeem flag immediately so Redeem does not flash after
    // logout/login before /me/ returns.
    SubscriptionService.isPromoRedeemedLocally().then((v) {
      if (!mounted || !v) return;
      setState(() => _promoAlreadyRedeemed = true);
    });
    _load(force: true);
  }

  Future<void> _load({bool force = false}) async {
    final showSpinner = force && _offers.isEmpty;
    if (mounted && showSpinner) setState(() { _loading = true; _error = null; });
    try {
      await ApiService.restoreFarmerId();
      final token = ApiService.accessToken;
      final results = await Future.wait<Object?>([
        SubscriptionService.fetchOffers(force: force),
        if (token != null)
          SubscriptionService.fetchMe(force: force)
        else
          Future<void>.value(),
      ]);
      final offers = SubscriptionService.filterOffersForViewer(
        results.first as List<SubscriptionOffer>,
      );
      final redeemed = await SubscriptionService.resolvePromoAlreadyRedeemed();
      if (mounted) setState(() {
        _offers = offers;
        _loading = false;
        _error = null;
        _promoAlreadyRedeemed = redeemed;
      });
    } catch (e) {
      final redeemed = await SubscriptionService.resolvePromoAlreadyRedeemed();
      final noContent = e is SubscriptionApiException &&
          (e.statusCode == 204 || e.statusCode == 205);
      if (mounted) setState(() {
        if (noContent) {
          _offers = [];
          _error = null;
        } else {
          _error = _offers.isEmpty ? e.toString() : null;
        }
        _loading = false;
        _promoAlreadyRedeemed = redeemed;
      });
    }
  }

  void _goLoginThenReturn() {
    SubscriptionService.openOffersAfterLogin = true;
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    SubscriptionService.requestLoginForOffers?.call();
  }

  Future<void> _redeemOffer() async {
    if (_redeeming || _promoAlreadyRedeemed) return;
    if (ApiService.accessToken == null || ApiService.accessToken!.isEmpty) {
      _goLoginThenReturn();
      return;
    }
    setState(() => _redeeming = true);
    try {
      await SubscriptionService.startPromoTrial();
      try { await SubscriptionService.fetchMe(force: true); } catch (_) {}
      await SubscriptionService.markPromoRedeemedLocally();
      if (!mounted) return;
      setState(() {
        _redeeming = false;
        // Always lock the button after a successful redeem — even if /me/
        // has not yet reflected premium/trial flags.
        _promoAlreadyRedeemed = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Offer redeemed — full access is now active.')),
      );
    } on SubscriptionApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 401) {
        setState(() => _redeeming = false);
        _goLoginThenReturn();
        return;
      }
      final already = e.statusCode == 409;
      if (already) {
        await SubscriptionService.markPromoRedeemedLocally();
        try { await SubscriptionService.fetchMe(force: true); } catch (_) {}
      }
      setState(() {
        _redeeming = false;
        if (already) _promoAlreadyRedeemed = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            already
                ? (e.message.isNotEmpty
                    ? e.message
                    : 'Offer already active on this account')
                : e.message,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _redeeming = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiService.friendlyError(e))),
      );
    }
  }

  Future<void> _shareOffer(SubscriptionOffer offer) async {
    var text = offer.whatsAppShareText;
    final url = offer.shareUrl?.trim() ?? '';
    if (url.isNotEmpty && !text.contains(url)) {
      text = '$text\n$url';
    }
    final uri = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}');
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the sharing app.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the sharing app.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F4EE),
      appBar: AppBar(
        title: const TX('Offers & subscription'),
        backgroundColor: const Color(0xFFF7F4EE),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFEFE8DC),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(children: [
              _tab('Offers', false),
              _tab('Plans', true),
            ]),
          ),
        ),
        Expanded(child: IndexedStack(
          index: _showPlans ? 1 : 0,
          children: [
            _offersBody(),
            const PaywallScreen(embedded: true),
          ],
        )),
      ]),
    );
  }

  Widget _tab(String title, bool plans) {
    final selected = _showPlans == plans;
    return Expanded(child: GestureDetector(
      onTap: () => setState(() => _showPlans = plans),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2E7D32) : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(plans ? Icons.workspace_premium_rounded : Icons.local_offer_outlined,
            size: 17, color: selected ? Colors.white : const Color(0xFF2E7D32)),
          const SizedBox(width: 7),
          Text(title, style: TextStyle(fontWeight: FontWeight.w800,
            color: selected ? Colors.white : const Color(0xFF5D4037))),
        ]),
      ),
    ));
  }

  Widget _offersBody() {
    final plan = SubscriptionService.cachedPlan;
    final until = plan?.endsAt;
    return RefreshIndicator(
        onRefresh: () => _load(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            if (plan != null)
              Card(elevation: 1, color: Colors.white, child: ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: Text(plan.name),
                subtitle: Text(SubscriptionService.hasFullAccess
                    ? (until == null ? 'Access active' : 'Access until ${formatOfferIstDate(until)}')
                    : 'Access is not active'),
                trailing: SubscriptionService.hasFullAccess
                    ? const Icon(Icons.check_circle, color: Colors.green)
                    : null,
              )),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
            else if (_error != null)
              Card(child: ListTile(
                title: const TX('Could not load offers'),
                subtitle: Text(_error!),
                trailing: IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
              ))
            else if (_offers.isEmpty)
              const Card(child: Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: TX('No offers right now')),
              ))
            else
              ..._offers.map(_offerCard),
          ],
        ),
    );
  }

  Widget _offerCard(SubscriptionOffer offer) {
    final duration = offer.durationLabel;
    final dates = offer.validityLabel;
    final planCode = offer.grantPlanCode;
    final promo = offer.isPromoRedeemable;
    final trialRedeem = offer.isShortFreeTrial;

    // Plain cards (incl. 3-day FREE_TRIAL) — Redeem when it's a short trial.
    if (!promo) {
      return Card(
        margin: const EdgeInsets.only(bottom: 13),
        elevation: 2,
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(offer.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            if (offer.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(offer.description),
            ],
            if (duration != null || planCode != null || dates != null) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (duration != null) Chip(label: Text(duration)),
                if (planCode != null)
                  Chip(label: Text('${planCode[0].toUpperCase()}${planCode.substring(1)}')),
                if (dates != null) Chip(label: Text(dates)),
              ]),
            ],
            const SizedBox(height: 12),
            if (trialRedeem)
              Row(children: [
                Expanded(
                  child: FilledButton(
                    onPressed:
                        (_promoAlreadyRedeemed || _redeeming) ? null : _redeemOffer,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF2E7D32),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFA5D6A7),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: _redeeming
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            _promoAlreadyRedeemed
                                ? tr('Already redeemed')
                                : tr('Redeem'),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: tr('Share this offer'),
                  onPressed: () => _shareOffer(offer),
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFE8F5E9),
                    foregroundColor: const Color(0xFF2E7D32),
                  ),
                  icon: const Icon(Icons.ios_share_rounded),
                ),
              ])
            else
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton.filled(
                  tooltip: tr('Share this offer'),
                  onPressed: () => _shareOffer(offer),
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.ios_share_rounded),
                ),
              ),
          ]),
        ),
      );
    }

    // Promo row from API only — festival chrome is drawn (no GIF / local asset).
    // Card disappears when GET /api/offers/ no longer returns this row.
    return Card(
      margin: const EdgeInsets.only(bottom: 13),
      elevation: 6,
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF7A0038),
              Color(0xFFB0004F),
              Color(0xFFD81B60),
            ],
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x55AD1457),
              blurRadius: 18,
              offset: Offset(0, 8),
            ),
          ],
        ),
        padding: const EdgeInsets.all(10),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFFFFE4EC),
                Color(0xFFF8BBD0),
                Color(0xFFF48FB1),
              ],
            ),
            border: Border.all(color: const Color(0xFFFFD54F), width: 1.6),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(painter: _DiwaliFestivePainter()),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 20, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      offer.title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 22,
                        height: 1.15,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.2,
                        color: Color(0xFF4A148C),
                        shadows: [
                          Shadow(color: Color(0x66FFFFFF), blurRadius: 8),
                        ],
                      ),
                    ),
                    if (offer.description.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        offer.description,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13.5,
                          height: 1.35,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF6A1B9A),
                        ),
                      ),
                    ],
                    if (duration != null || planCode != null || dates != null) ...[
                      const SizedBox(height: 14),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (duration != null)
                            _festiveChip(duration, const Color(0xFFFFF59D), const Color(0xFFF9A825)),
                          if (planCode != null)
                            _festiveChip(
                              '${planCode[0].toUpperCase()}${planCode.substring(1)}',
                              const Color(0xFFE1BEE7),
                              const Color(0xFF7B1FA2),
                            ),
                          if (dates != null)
                            _festiveChip(dates, Colors.white, const Color(0xFF4A148C)),
                        ],
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: (_promoAlreadyRedeemed || _redeeming) ? null : _redeemOffer,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF311B92),
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: const Color(0xFFB39DDB),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: _redeeming
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  _promoAlreadyRedeemed ? 'Already redeemed' : 'Redeem',
                                  style: const TextStyle(fontWeight: FontWeight.w800),
                                ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        tooltip: 'Share this offer',
                        onPressed: () => _shareOffer(offer),
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0xFFFFD54F),
                          foregroundColor: const Color(0xFF4A148C),
                        ),
                        icon: const Icon(Icons.ios_share_rounded),
                      ),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _festiveChip(String label, Color bg, Color border) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border, width: 1.2),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 12.5,
          color: border,
        ),
      ),
    );
  }
}

/// Festival accents inspired by the Diwali reference (mandala, paisley,
/// lanterns, sparkles). Drawn in code — no bundled festival asset, and only
/// shown while a promo row exists in GET /api/offers/.
class _DiwaliFestivePainter extends CustomPainter {
  static const _magenta = Color(0xFFAD1457);
  static const _purple = Color(0xFF6A1B9A);
  static const _yellow = Color(0xFFFFD54F);
  static const _pink = Color(0xFFF06292);
  static const _deep = Color(0xFF4A148C);

  @override
  void paint(Canvas canvas, Size size) {
    _drawMandalaWatermark(canvas, size);
    _drawHalfMandala(canvas, Offset(-18, size.height * 0.42), 54);
    _drawHalfMandala(canvas, Offset(size.width + 18, size.height * 0.55), 48, flip: true);
    _drawPaisley(canvas, Offset(size.width * 0.78, 36), 0.55, -0.4);
    _drawPaisley(canvas, Offset(size.width * 0.18, size.height - 52), 0.48, 2.4);
    _drawLantern(canvas, const Offset(28, 8), 0.85);
    _drawLantern(canvas, const Offset(52, 4), 0.65);
    _drawLotus(canvas, Offset(size.width - 36, size.height - 28), 14);
    _drawSparkles(canvas, size);
  }

  void _drawMandalaWatermark(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = _magenta.withOpacity(0.07)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var row = 0; row < 4; row++) {
      for (var col = 0; col < 5; col++) {
        final c = Offset(col * size.width / 4.2, row * size.height / 3.2);
        for (var r = 8.0; r <= 22; r += 7) {
          canvas.drawCircle(c, r, paint);
        }
      }
    }
  }

  void _drawHalfMandala(Canvas canvas, Offset center, double radius, {bool flip = false}) {
    final layers = <Color>[_deep, _pink, _yellow, _purple];
    for (var i = 0; i < layers.length; i++) {
      final r = radius - i * 9;
      if (r <= 0) break;
      final paint = Paint()
        ..color = layers[i].withOpacity(0.55)
        ..style = PaintingStyle.fill;
      final path = Path()
        ..moveTo(center.dx, center.dy)
        ..arcTo(
          Rect.fromCircle(center: center, radius: r),
          flip ? -math.pi / 2 : math.pi / 2,
          flip ? math.pi : -math.pi,
          false,
        )
        ..close();
      canvas.drawPath(path, paint);
    }
    final petal = Paint()..color = _yellow.withOpacity(0.7);
    for (var i = 0; i < 7; i++) {
      final base = flip ? -math.pi / 2 : math.pi / 2;
      final a = base + (flip ? 1 : -1) * (i / 6) * math.pi;
      final p = center + Offset(math.cos(a) * (radius - 6), math.sin(a) * (radius - 6));
      canvas.drawCircle(p, 3.2, petal);
    }
  }

  void _drawPaisley(Canvas canvas, Offset tip, double scale, double rotation) {
    canvas.save();
    canvas.translate(tip.dx, tip.dy);
    canvas.rotate(rotation);
    canvas.scale(scale);
    final body = Path()
      ..moveTo(0, 0)
      ..cubicTo(28, -8, 46, 10, 38, 36)
      ..cubicTo(32, 56, 8, 58, 0, 40)
      ..cubicTo(-6, 28, -8, 8, 0, 0)
      ..close();
    canvas.drawPath(body, Paint()..color = _purple.withOpacity(0.85));
    final inner = Path()
      ..moveTo(6, 10)
      ..cubicTo(22, 6, 30, 18, 24, 32)
      ..cubicTo(20, 42, 10, 42, 6, 32)
      ..close();
    canvas.drawPath(inner, Paint()..color = _pink.withOpacity(0.9));
    canvas.drawCircle(const Offset(14, 20), 4.5, Paint()..color = _yellow);
    canvas.restore();
  }

  void _drawLantern(Canvas canvas, Offset top, double scale) {
    canvas.save();
    canvas.translate(top.dx, top.dy);
    canvas.scale(scale);
    final string = Paint()
      ..color = Colors.white.withOpacity(0.85)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(0, 0), const Offset(0, 10), string);

    final diamond = Path()
      ..moveTo(0, 10)
      ..lineTo(10, 22)
      ..lineTo(0, 40)
      ..lineTo(-10, 22)
      ..close();
    canvas.drawPath(diamond, Paint()..color = _purple);
    canvas.drawPath(
      diamond,
      Paint()
        ..color = _yellow
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.drawCircle(const Offset(0, 22), 3.2, Paint()..color = _yellow);
    canvas.drawLine(
      const Offset(0, 40),
      const Offset(0, 48),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(const Offset(0, 50), 2.2, Paint()..color = _yellow);
    canvas.restore();
  }

  void _drawLotus(Canvas canvas, Offset c, double r) {
    final petal = Paint()..color = _pink.withOpacity(0.9);
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3;
      final p = c + Offset(math.cos(a) * r * 0.55, math.sin(a) * r * 0.55);
      canvas.drawOval(
        Rect.fromCenter(center: p, width: r * 0.9, height: r * 0.55),
        petal,
      );
    }
    canvas.drawCircle(c, r * 0.28, Paint()..color = _yellow);
  }

  void _drawSparkles(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white.withOpacity(0.85);
    final points = <Offset>[
      Offset(size.width * 0.42, 18),
      Offset(size.width * 0.62, 28),
      Offset(size.width * 0.88, size.height * 0.38),
      Offset(size.width * 0.35, size.height * 0.72),
      Offset(size.width * 0.55, size.height - 22),
    ];
    for (final p in points) {
      canvas.drawCircle(p, 1.8, paint);
      canvas.drawLine(p + const Offset(-4, 0), p + const Offset(4, 0), paint..strokeWidth = 1);
      canvas.drawLine(p + const Offset(0, -4), p + const Offset(0, 4), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
