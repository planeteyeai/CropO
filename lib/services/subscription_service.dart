import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Color;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_env.dart';
import 'api_service.dart' show ApiService;

// ═══════════════════════════════════════════════════════════════════════════
//  SUBSCRIPTION SERVICE
//
//  Client for the Cropo Payment backend (`/api/subscriptions/...`), per the
//  backend team's frontend implementation guide. Razorpay TEST mode — no
//  real money moves. The one hard rule from that guide worth restating
//  here: a feature is only ever unlocked after POST /verify/ succeeds —
//  never from the Razorpay SDK's own "success" callback alone, since that
//  only means the payment sheet closed without error, not that the
//  backend has actually validated and activated anything.
// ═══════════════════════════════════════════════════════════════════════════

class SubscriptionPlan {
  final String code;   // 'free' | 'basic' | 'standard' | 'premium' | 'trial'
  final String name;
  final double priceMonthly;
  final double priceAnnual;
  final double? priceOneTime;   // trial only — ₹11
  final int? durationDays;      // trial length in days, from the backend (currently 3)
  final String currency;
  final List<String> features;
  final int? chatLimitPerDay;   // null = unlimited
  final ReportPlanLimits? farmReport;
  final List<String> billingOptions;

  const SubscriptionPlan({
    required this.code,
    required this.name,
    required this.priceMonthly,
    required this.priceAnnual,
    this.priceOneTime,
    this.durationDays,
    required this.currency,
    required this.features,
    this.chatLimitPerDay,
    this.farmReport,
    this.billingOptions = const [],
  });

  factory SubscriptionPlan.fromJson(Map<String, dynamic> j) => SubscriptionPlan(
    code: j['code']?.toString() ?? '',
    name: j['name']?.toString() ?? '',
    priceMonthly: (j['price_monthly'] as num?)?.toDouble() ?? 0,
    priceAnnual: (j['price_annual'] as num?)?.toDouble() ?? 0,
    priceOneTime: (j['price_one_time'] as num?)?.toDouble(),
    durationDays: (j['duration_days'] as num?)?.toInt(),
    currency: j['currency']?.toString() ?? 'INR',
    features: (j['features'] as List?)?.map((e) => e.toString()).toList() ?? [],
    chatLimitPerDay: (j['chat_limit_per_day'] as num?)?.toInt(),
    farmReport: j['farm_report'] != null
        ? ReportPlanLimits.fromJson(j['farm_report'] as Map<String, dynamic>) : null,
    billingOptions: (j['billing_options'] as List?)?.map((e) => e.toString()).toList() ?? [],
  );

  bool get isTrial => code == 'trial';
  bool get isFree => code == 'free';
}

/// A plan's farm-report entitlement, from GET /plans/'s farm_report block —
/// distinct from ReportUsage below, which is the farmer's CURRENT
/// consumption of that entitlement (from GET /me/).
class ReportPlanLimits {
  final int? periodDays;   // null on trial (no periodic limit at all)
  final int? freeCount;
  final bool payPerUse;
  final int payPerUsePaise;

  const ReportPlanLimits({
    this.periodDays,
    this.freeCount,
    required this.payPerUse,
    required this.payPerUsePaise,
  });

  factory ReportPlanLimits.fromJson(Map<String, dynamic> j) => ReportPlanLimits(
    periodDays: (j['period_days'] as num?)?.toInt(),
    freeCount: (j['free_count'] as num?)?.toInt(),
    payPerUse: j['pay_per_use'] == true,
    payPerUsePaise: (j['pay_per_use_paise'] as num?)?.toInt() ?? 0,
  );
}

class ActivePlanStatus {
  final String code;
  final String name;
  final String status;   // 'active', etc.
  final String source;   // 'plan' | 'payment'
  final String billing;  // 'none' | 'monthly' | 'annual'
  final DateTime? startsAt;
  final DateTime? endsAt;

  const ActivePlanStatus({
    required this.code,
    required this.name,
    required this.status,
    required this.source,
    required this.billing,
    this.startsAt,
    this.endsAt,
  });

  factory ActivePlanStatus.fromJson(Map<String, dynamic> j) => ActivePlanStatus(
    // Backends have sent either `code` or `plan_code`.
    code: (j['code'] ?? j['plan_code'])?.toString() ?? 'free',
    name: j['name']?.toString() ?? 'Free',
    status: j['status']?.toString() ?? 'active',
    source: j['source']?.toString() ?? 'plan',
    billing: j['billing']?.toString() ?? 'none',
    startsAt: DateTime.tryParse(j['starts_at']?.toString() ?? ''),
    endsAt: DateTime.tryParse(j['ends_at']?.toString() ?? ''),
  );

  bool get isFree => code.trim().toLowerCase() == 'free';

  /// Whole days left until endsAt, or null if this plan never expires
  /// (free plan, or the backend didn't send an end date). Never negative
  /// — an already-passed end date reads as 0, not a negative countdown.
  int? get daysRemaining {
    if (endsAt == null) return null;
    final diff = endsAt!.difference(DateTime.now()).inHours;
    return diff <= 0 ? 0 : (diff / 24).ceil();
  }

  bool get isExpired => endsAt != null && DateTime.now().isAfter(endsAt!);
  bool get isPremium {
    final c = code.trim().toLowerCase();
    return c == 'premium' || c.contains('premium');
  }

  /// Status strings vary by backend / promo grants — treat common paid
  /// values as active, and only reject clear cancelled/expired labels.
  bool get isActivelyPaid {
    if (isExpired) return false;
    final s = status.trim().toLowerCase();
    if (s == 'cancelled' || s == 'canceled' || s == 'expired' || s == 'inactive') {
      return false;
    }
    return true;
  }
}

/// From GET /me/'s "trial" block — lifetime trial eligibility plus the
/// current 7-day window if one is active.
/// From GET /me/'s "trial" block. The backend now starts a 3-day trial
/// automatically once per account (no purchase, no Razorpay) — this
/// model reflects that: is_trial_active means the farmer is inside the
/// free window right now, and show_plans is the hard signal from the
/// backend that the trial just ended and the plan screen must be
/// shown. Both flags come from the server; the app does not compute
/// either one itself.
class TrialStatus {
  final bool isTrialActive;
  final bool trialUsed;
  final bool showPlans;
  final DateTime? trialExpiresAt;
  final int? durationDays;

  const TrialStatus({
    required this.isTrialActive,
    required this.trialUsed,
    this.showPlans = false,
    this.trialExpiresAt,
    this.durationDays,
  });

  factory TrialStatus.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const TrialStatus(isTrialActive: false, trialUsed: false);
    return TrialStatus(
      isTrialActive: j['is_trial_active'] == true,
      trialUsed: j['trial_used'] == true,
      showPlans: j['show_plans'] == true,
      trialExpiresAt: DateTime.tryParse(j['trial_expires_at']?.toString() ?? ''),
      durationDays: (j['duration_days'] as num?)?.toInt(),
    );
  }
}

/// From GET /me/'s "usage.chat" block — today's chatbot message count
/// against the plan's daily limit. limitPerDay null means unlimited
/// (Premium / active Trial) — the UI should hide the counter entirely
/// in that case rather than show "3/null".
class ChatUsage {
  final int usedToday;
  final int? limitPerDay;
  final DateTime? resetsAt;

  const ChatUsage({required this.usedToday, this.limitPerDay, this.resetsAt});

  factory ChatUsage.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const ChatUsage(usedToday: 0);
    return ChatUsage(
      usedToday: (j['used_today'] as num?)?.toInt() ?? 0,
      limitPerDay: (j['limit_per_day'] as num?)?.toInt(),
      resetsAt: DateTime.tryParse(j['resets_at']?.toString() ?? ''),
    );
  }

  bool get isUnlimited => limitPerDay == null;
  int? get remaining => limitPerDay == null ? null : (limitPerDay! - usedToday).clamp(0, limitPerDay!);
}

/// From GET /me/'s "usage.farm_report" block — the farmer's current
/// consumption of their plan's periodic free-report entitlement, plus
/// whether a ₹5 pay-per-use report is available once that's used up.
class ReportUsage {
  final int usedInPeriod;
  final int? limitInPeriod;
  final DateTime? periodResetsAt;
  final bool payPerUseAvailable;
  final int pricePaise;

  const ReportUsage({
    required this.usedInPeriod,
    this.limitInPeriod,
    this.periodResetsAt,
    required this.payPerUseAvailable,
    required this.pricePaise,
  });

  factory ReportUsage.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const ReportUsage(usedInPeriod: 0, payPerUseAvailable: false, pricePaise: 0);
    return ReportUsage(
      usedInPeriod: (j['used_in_period'] as num?)?.toInt() ?? 0,
      limitInPeriod: (j['limit_in_period'] as num?)?.toInt(),
      periodResetsAt: DateTime.tryParse(j['period_resets_at']?.toString() ?? ''),
      payPerUseAvailable: j['pay_per_use_available'] == true,
      pricePaise: (j['price_paise'] as num?)?.toInt() ?? 0,
    );
  }

  bool get hasFreeSlotLeft => limitInPeriod == null || usedInPeriod < limitInPeriod!;
}

class SubscriptionOrder {
  final String razorpayOrderId;
  final String razorpayKeyId;
  final int amountPaise;
  final String currency;
  final String planCode;
  final String billing;
  final double amountDisplay;

  const SubscriptionOrder({
    required this.razorpayOrderId,
    required this.razorpayKeyId,
    required this.amountPaise,
    required this.currency,
    required this.planCode,
    required this.billing,
    required this.amountDisplay,
  });

  factory SubscriptionOrder.fromJson(Map<String, dynamic> j) => SubscriptionOrder(
    razorpayOrderId: j['razorpay_order_id']?.toString() ?? '',
    razorpayKeyId: j['razorpay_key_id']?.toString() ?? '',
    amountPaise: (j['amount'] as num?)?.toInt() ?? 0,
    currency: j['currency']?.toString() ?? 'INR',
    planCode: j['plan_code']?.toString() ?? '',
    billing: j['billing']?.toString() ?? '',
    amountDisplay: (j['amount_display'] as num?)?.toDouble() ?? 0,
  );
}

/// Promotional offer returned by the public `/api/offers/` endpoint.
/// Required fields are always parsed; optional promo fields (dates, grant,
/// image, share_text, share_url) must not crash when absent.
class SubscriptionOffer {
  final String id;
  final String title;
  final String description;
  final String offerType;
  final int? trialDays;
  final bool isActive;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final int? grantDays;
  final String? grantPlanCode;
  final String? imageMime;
  final String? imageBase64;
  final String? imageUrl;
  final String? imagePosterMime;
  final String? imagePosterUrl;
  final String? shareText;
  final String? shareUrl;

  const SubscriptionOffer({
    required this.id,
    required this.title,
    required this.description,
    required this.offerType,
    required this.trialDays,
    required this.isActive,
    this.startsAt,
    this.endsAt,
    this.grantDays,
    this.grantPlanCode,
    this.imageMime,
    this.imageBase64,
    this.imageUrl,
    this.imagePosterMime,
    this.imagePosterUrl,
    this.shareText,
    this.shareUrl,
  });

  factory SubscriptionOffer.fromJson(Map<String, dynamic> json) {
    String? optString(String key) {
      final value = json[key];
      if (value == null) return null;
      final text = value.toString().trim();
      return text.isEmpty ? null : text;
    }

    int? optInt(String key) {
      final value = json[key];
      if (value is num) return value.toInt();
      if (value is String) return int.tryParse(value.trim());
      return null;
    }

    DateTime? optDate(String key) {
      final raw = optString(key);
      if (raw == null) return null;
      return DateTime.tryParse(raw);
    }

    return SubscriptionOffer(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      offerType: json['offer_type']?.toString() ?? '',
      trialDays: optInt('trial_days'),
      isActive: json['is_active'] == true,
      startsAt: optDate('starts_at'),
      endsAt: optDate('ends_at'),
      grantDays: optInt('grant_days'),
      grantPlanCode: optString('grant_plan_code'),
      imageMime: optString('image_mime'),
      imageBase64: optString('image_base64'),
      imageUrl: optString('image_url'),
      imagePosterMime: optString('image_poster_mime'),
      imagePosterUrl: optString('image_poster_url'),
      shareText: optString('share_text'),
      shareUrl: optString('share_url'),
    );
  }

  /// WhatsApp body. Backend `share_text` is the only promo copy.
  /// Fallback is title + description — never duration, dates, or festival sentences.
  String get whatsAppShareText {
    final share = shareText?.trim() ?? '';
    if (share.isNotEmpty) return share;
    return [title, description]
        .where((s) => s.trim().isNotEmpty)
        .join('\n');
  }

  int? get durationDays => grantDays ?? trialDays;

  /// Farmer-facing visibility: only `is_active: true` rows from GET /api/offers/.
  /// Inactive or empty-title rows must not drive the opening poster or Offers UI.
  bool get isDisplayable => isActive && title.trim().isNotEmpty;

  /// Opening full-screen image trail / poster.
  ///
  /// Only when the backend actively sends an offer with a real image
  /// payload. Empty `/api/offers/` (or rows without image / inactive) →
  /// the app must NOT show any opening poster component.
  bool get isOpeningPosterEligible => isDisplayable && hasOfferImage;

  /// Promo grant card from GET /api/offers/ (e.g. id 100001 / grant_days 365).
  /// The plain 3-day trial row has no grant — Redeem is only on this card.
  /// Never use DateTime.now() here; if the API stops returning the row, the
  /// Offers screen simply omits it.
  bool get isPromoRedeemable {
    if (id == '100001') return true;
    if (grantDays != null && grantDays! > 0) return true;
    if (trialDays != null && trialDays! >= 365) return true;
    if (grantPlanCode != null && grantPlanCode!.isNotEmpty) return true;
    return false;
  }

  /// Plain short free-trial row (e.g. "3 Days Free Trial") — not a promo grant.
  /// Premium / full-access farmers must never see these.
  bool get isShortFreeTrial {
    if (isPromoRedeemable) return false;
    final type = offerType.trim().toUpperCase();
    final days = trialDays ?? durationDays;
    final titleL = title.trim().toLowerCase();
    final looksLikeTrial = type.contains('FREE_TRIAL') ||
        type == 'TRIAL' ||
        titleL.contains('free trial') ||
        titleL.contains('3 day') ||
        titleL.contains('3-day');
    if (!looksLikeTrial) return false;
    if (days == null) return type.contains('FREE_TRIAL') || titleL.contains('free trial');
    return days > 0 && days < 30;
  }

  /// Shows a Redeem button — promo grant cards and the 3-day free trial.
  bool get isRedeemable => isPromoRedeemable || isShortFreeTrial;

  bool get hasOfferImage =>
      decodedImageBytes != null ||
      resolvedPosterUrl != null ||
      resolvedImageUrl != null;

  /// Optional still from `image_poster_url` when inline / main GIF is absent.
  String? get resolvedPosterUrl => _absoluteOfferUrl(imagePosterUrl);

  /// Absolute URL for `image_url` (same GIF as base64 when both are set).
  /// Always the Django host, never the Chrome proxy on 127.0.0.1:8006.
  String? get resolvedImageUrl => _absoluteOfferUrl(imageUrl);

  String? _absoluteOfferUrl(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return null;
    final String url;
    if (value.startsWith('http://') || value.startsWith('https://')) {
      url = value;
    } else {
      final base = AppEnv.directApiBaseUrl;
      url = value.startsWith('/') ? '$base$value' : '$base/$value';
    }
    return AppEnv.offerImageUrl(url);
  }

  /// Duration copy derived only from the numeric day count the API sent.
  String? get durationLabel {
    final days = durationDays;
    if (days == null || days <= 0) return null;
    if (days % 365 == 0) {
      final years = days ~/ 365;
      return years == 1 ? '1 year' : '$years years';
    }
    return days == 1 ? '1 day' : '$days days';
  }

  /// Validity window in IST, only when both timestamps are present.
  String? get validityLabel {
    if (startsAt == null || endsAt == null) return null;
    return '${formatOfferIstDate(startsAt!)} – ${formatOfferIstDate(endsAt!)}';
  }

  /// Decode optional `image_base64`. May be animated GIF (`R0lGOD…` /
  /// `image/gif`) or a still JPEG — do not branch on title or assume JPEG.
  Uint8List? get decodedImageBytes {
    final raw = imageBase64;
    if (raw == null || raw.isEmpty) return null;
    try {
      var payload = raw.trim();
      const marker = 'base64,';
      final markerAt = payload.indexOf(marker);
      if (markerAt != -1) payload = payload.substring(markerAt + marker.length);
      payload = payload.replaceAll(RegExp(r'\s+'), '');
      if (payload.isEmpty) return null;
      return Uint8List.fromList(base64Decode(payload));
    } catch (_) {
      return null;
    }
  }
}

String formatOfferIstDate(DateTime value) {
  final ist = value.toUtc().add(const Duration(hours: 5, minutes: 30));
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${ist.day} ${months[ist.month - 1]} ${ist.year}';
}

/// Thrown for any non-2xx response from a subscription endpoint, carrying
/// the backend's own `message` (or `detail`, or `error`) so callers can
/// show it directly rather than a generic "something went wrong".
class SubscriptionApiException implements Exception {
  final String message;
  final int? statusCode;
  final String? requiredPlan; // present on 403 "feature locked" responses
  const SubscriptionApiException(this.message, {this.statusCode, this.requiredPlan});
  @override
  String toString() => message;
}

/// Thrown by checkChatQuota() on a 429 — daily chat limit hit.
class ChatQuotaExceededException implements Exception {
  final String message;
  final DateTime? resetsAt;
  final String? upgradeHintPlan;
  const ChatQuotaExceededException({required this.message, this.resetsAt, this.upgradeHintPlan});
  @override
  String toString() => message;
}

/// Thrown by generateFarmReport() on a 402 — free periodic slot used up.
/// payPerUseAvailable tells the caller whether to offer the ₹5 flow next
/// (false on Premium, which has no pay-per-use path).
class ReportQuotaExceededException implements Exception {
  final bool payPerUseAvailable;
  final int pricePaise;
  final DateTime? periodResetsAt;
  const ReportQuotaExceededException({
    required this.payPerUseAvailable, required this.pricePaise, this.periodResetsAt,
  });
}

class SubscriptionService {
  SubscriptionService._();

  static String get _base => '${AppEnv.apiBaseUrl}/api/subscriptions';

  static List<SubscriptionOffer>? cachedOffers;
  static List<SubscriptionPlan>? cachedPlans;
  static Future<List<SubscriptionOffer>>? _offersInFlight;
  static Future<List<SubscriptionPlan>>? _plansInFlight;
  static Future<({ActivePlanStatus plan, Map<String, String> features})>? _meInFlight;

  /// Public offer list. Contract is a raw JSON array; wrapped `{data|results|offers}`
  /// envelopes are accepted so older backends still work. Order is API order.
  /// Availability is whatever the backend returns — the client never hides a
  /// card with a local calendar check.
  ///
  /// Repeat visits reuse [cachedOffers] so the Offers screen does not wait
  /// on ngrok again. Pass [force] on pull-to-refresh.
  static Future<List<SubscriptionOffer>> fetchOffers({bool force = false}) async {
    if (!force && cachedOffers != null) return cachedOffers!;
    if (_offersInFlight != null) return _offersInFlight!;
    final pending = _loadOffersFromNetwork();
    _offersInFlight = pending;
    try {
      return await pending;
    } finally {
      if (identical(_offersInFlight, pending)) _offersInFlight = null;
    }
  }

  static Future<List<SubscriptionOffer>> _loadOffersFromNetwork() async {
    final resp = await http.get(
      Uri.parse('${AppEnv.apiBaseUrl}/api/offers/'),
      headers: _publicHeaders,
    );
    // 204/205 = intentionally no offers → hide opening poster + offer cards.
    if (resp.statusCode == 204 || resp.statusCode == 205) {
      cachedOffers = const [];
      return const [];
    }
    final body = resp.body.trim();
    if (resp.statusCode == 200 && body.isEmpty) {
      cachedOffers = const [];
      return const [];
    }
    dynamic decoded;
    try { decoded = body.isEmpty ? null : jsonDecode(body); } catch (_) { decoded = null; }
    final rows = _offerListFrom(decoded);
    if (resp.statusCode == 200 && rows != null) {
      final list = rows
          .whereType<Map>()
          .map((item) => SubscriptionOffer.fromJson(Map<String, dynamic>.from(item)))
          .where((o) => o.isDisplayable)
          .toList();
      cachedOffers = list;
      return list;
    }
    throw SubscriptionApiException('Could not load offers.', statusCode: resp.statusCode);
  }

  static List<dynamic>? _offerListFrom(dynamic decoded) {
    if (decoded is List) return decoded;
    if (decoded is Map) {
      final inner = decoded['data'] ?? decoded['results'] ?? decoded['offers'];
      if (inner is List) return inner;
    }
    return null;
  }

  static Map<String, String> get _publicHeaders => {
    'Accept': 'application/json',
    ...AppEnv.farmerApiAuthHeaders(),
    if (AppEnv.apiBaseUrl.contains('ngrok-free.dev') ||
        AppEnv.apiBaseUrl.contains('ngrok.io'))
      'ngrok-skip-browser-warning': 'true',
  };

  static Map<String, String> get _authHeaders => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    ...AppEnv.farmerApiAuthHeaders(farmerJwt: ApiService.accessToken),
    if (AppEnv.apiBaseUrl.contains('ngrok-free.dev') ||
        AppEnv.apiBaseUrl.contains('ngrok.io'))
      'ngrok-skip-browser-warning': 'true',
  };

  // ── In-memory cache — populated by fetchMe(), read synchronously by
  // isFeatureActive() so most feature-gate checks across the app don't
  // need to await a network round-trip on every tap. Refreshed after
  // login and after every successful payment verification.
  static Map<String, String>? cachedFeatures;
  static ActivePlanStatus? cachedPlan;
  static TrialStatus? cachedTrial;
  static ChatUsage? cachedChatUsage;
  static ReportUsage? cachedReportUsage;

  /// Set when Redeem hits 401 so login can return the farmer to Offers.
  /// Never used to auto-call start-trial — they still tap Redeem.
  static bool openOffersAfterLogin = false;
  static void Function()? requestLoginForOffers;

  /// Always-free screens from the payment guide. Everything else is
  /// driven by GET /me/ `features` (plus trial / Premium shortcuts).
  static const Set<String> _alwaysFreeFeatureCodes = {
    'measurement',
    'visualization_3d',
  };

  /// True when GET /me/ says this farmer already has full access.
  /// Trial window OR a paid Premium plan — never inferred from dates alone.
  static bool get hasFullAccess {
    if (cachedTrial?.isTrialActive == true) return true;
    final plan = cachedPlan;
    return plan != null && plan.isPremium && plan.isActivelyPaid;
  }

  /// Paid Premium (not merely an active short trial).
  static bool get isPremiumSubscriber {
    final plan = cachedPlan;
    return plan != null && plan.isPremium && plan.isActivelyPaid;
  }

  /// Offers visible to the current viewer. Premium never sees the 3-day
  /// free-trial card / image trail.
  static List<SubscriptionOffer> filterOffersForViewer(
      List<SubscriptionOffer> offers) {
    final hideTrial = isPremiumSubscriber || hasFullAccess;
    return offers.where((o) {
      if (!o.isDisplayable) return false;
      if (hideTrial && o.isShortFreeTrial) return false;
      return true;
    }).toList();
  }

  /// Whether the promo Redeem button should stay disabled.
  ///
  /// Do NOT use [ActivePlanStatus.isPremium] alone — start-trial grants often
  /// land as an active trial / grant source while plan code is still free or
  /// non-premium, which made Redeem reappear after logout/login.
  static bool get hasRedeemedPromoOffer {
    if (hasFullAccess) return true;
    final trial = cachedTrial;
    if (trial != null && (trial.isTrialActive || trial.trialUsed)) return true;
    final plan = cachedPlan;
    if (plan == null) return false;
    if (plan.isPremium && plan.isActivelyPaid) return true;
    final src = plan.source.trim().toLowerCase();
    final grantLike = src.contains('trial') ||
        src.contains('promo') ||
        src.contains('grant') ||
        src.contains('offer');
    if (grantLike && !plan.isFree && plan.isActivelyPaid) return true;
    return false;
  }

  /// In-session flag so Redeem stays locked even before prefs/farmerId settle.
  static bool _promoRedeemedMemory = false;

  static String get _promoRedeemedPrefsKey {
    final id = ApiService.farmerId;
    return id == null ? 'promo_offer_redeemed_anon' : 'promo_offer_redeemed_$id';
  }

  /// Survives app kill / re-login when /me/ is slow or incomplete.
  static Future<void> markPromoRedeemedLocally() async {
    _promoRedeemedMemory = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_promoRedeemedPrefsKey, true);
      final id = ApiService.farmerId;
      if (id != null) {
        await prefs.setBool('promo_offer_redeemed_$id', true);
      }
    } catch (_) {}
  }

  static Future<bool> isPromoRedeemedLocally() async {
    if (_promoRedeemedMemory) return true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = ApiService.farmerId;
      if (id != null && prefs.getBool('promo_offer_redeemed_$id') == true) {
        _promoRedeemedMemory = true;
        return true;
      }
      final anon = prefs.getBool('promo_offer_redeemed_anon') == true ||
          prefs.getBool('promo_offer_redeemed') == true;
      if (anon) {
        _promoRedeemedMemory = true;
        if (id != null) {
          await prefs.setBool('promo_offer_redeemed_$id', true);
        }
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> resolvePromoAlreadyRedeemed() async {
    if (hasRedeemedPromoOffer) {
      await markPromoRedeemedLocally();
      return true;
    }
    return isPromoRedeemedLocally();
  }

  static bool isFeatureActive(String featureCode) =>
      _alwaysFreeFeatureCodes.contains(featureCode) ||
      hasFullAccess || cachedFeatures?[featureCode] == 'active';

  static void clearSessionCache() {
    cachedFeatures = null;
    cachedPlan = null;
    cachedTrial = null;
    cachedChatUsage = null;
    cachedReportUsage = null;
    _meInFlight = null;
    // Drop in-memory only — per-farmer prefs stay so re-login still shows
    // "Already redeemed" before /me/ returns.
    _promoRedeemedMemory = false;
  }

  // ── 1) GET /plans/ — no auth ──────────────────────────────────────
  static Future<List<SubscriptionPlan>> fetchPlans({bool force = false}) async {
    if (!force && cachedPlans != null) return cachedPlans!;
    if (_plansInFlight != null) return _plansInFlight!;
    final pending = _loadPlansFromNetwork();
    _plansInFlight = pending;
    try {
      return await pending;
    } finally {
      if (identical(_plansInFlight, pending)) _plansInFlight = null;
    }
  }

  static Future<List<SubscriptionPlan>> _loadPlansFromNetwork() async {
    final resp = await http.get(Uri.parse('$_base/plans/'),
        headers: _publicHeaders);
    final body = _safeJson(resp.body);
    if (resp.statusCode == 200 && body['success'] == true) {
      final list = ((body['plans'] as List?) ?? [])
          .map((p) => SubscriptionPlan.fromJson(p as Map<String, dynamic>))
          .toList();
      cachedPlans = list;
      return list;
    }
    throw SubscriptionApiException(
        body['message']?.toString() ?? 'Could not load plans.', statusCode: resp.statusCode);
  }

  // ── 2) GET /me/ — auth required ───────────────────────────────────
  static Future<({ActivePlanStatus plan, Map<String, String> features})> fetchMe({bool force = false}) async {
    if (!force && cachedPlan != null) {
      return (plan: cachedPlan!, features: cachedFeatures ?? <String, String>{});
    }
    if (_meInFlight != null) return _meInFlight!;
    final pending = _loadMeFromNetwork();
    _meInFlight = pending;
    try {
      return await pending;
    } finally {
      if (identical(_meInFlight, pending)) _meInFlight = null;
    }
  }

  static Future<({ActivePlanStatus plan, Map<String, String> features})> _loadMeFromNetwork() async {
    final resp = await http.get(Uri.parse('$_base/me/'), headers: _authHeaders);
    final body = _safeJson(resp.body);
    if (resp.statusCode == 200 && (body['success'] == true || body['plan'] is Map)) {
      final planRaw = body['plan'];
      final plan = ActivePlanStatus.fromJson(
        planRaw is Map ? Map<String, dynamic>.from(planRaw) : <String, dynamic>{},
      );
      final featuresRaw = body['features'];
      final features = featuresRaw is Map
          ? Map<String, dynamic>.from(featuresRaw).map((k, v) => MapEntry(k.toString(), v.toString()))
          : <String, String>{};
      cachedPlan = plan;
      cachedFeatures = features;
      final trialRaw = body['trial'];
      cachedTrial = TrialStatus.fromJson(
        trialRaw is Map ? Map<String, dynamic>.from(trialRaw) : null,
      );
      final usageRaw = body['usage'];
      final usage = usageRaw is Map ? Map<String, dynamic>.from(usageRaw) : null;
      cachedChatUsage = ChatUsage.fromJson(
        usage?['chat'] is Map ? Map<String, dynamic>.from(usage!['chat'] as Map) : null,
      );
      cachedReportUsage = ReportUsage.fromJson(
        usage?['farm_report'] is Map ? Map<String, dynamic>.from(usage!['farm_report'] as Map) : null,
      );
      // Persist redeem so Offers stays locked across logout / app kill
      // even when /me/ is briefly incomplete next session.
      if (hasRedeemedPromoOffer) {
        await markPromoRedeemedLocally();
      }
      return (plan: plan, features: features);
    }
    if (resp.statusCode == 401) {
      throw const SubscriptionApiException('Session expired — please log in again.', statusCode: 401);
    }
    throw SubscriptionApiException(
        body['message']?.toString() ?? body['detail']?.toString() ?? 'Could not load your plan.',
        statusCode: resp.statusCode);
  }

  // ── Trial-expiry notice — shown once, not every app open ────────────
  // A trial's window ending is a genuine, farmer-facing event worth a
  // proactive popup ("your trial ended, here's what's now locked") —
  // but only the FIRST time it's noticed, not repeatedly on every single
  // app launch after that. Keyed by the exact expiry timestamp, so a
  // stale "already shown" flag from a previous device install (or a
  // future account that somehow gets a second trial) doesn't
  // permanently suppress a genuinely new expiry notice.
  static const _kTrialNoticeShownFor = 'trial_expiry_notice_shown_for_v1';

  /// True exactly once per trial expiry: the trial was used, is no
  /// longer active (window passed), and this specific expiry timestamp
  /// hasn't already triggered the popup.
  ///
  /// Never show for Premium / full-access users — `show_plans` can lag
  /// true on the backend after a successful upgrade.
  static Future<bool> shouldShowTrialExpiryNotice() async {
    if (hasFullAccess) return false;
    final plan = cachedPlan;
    if (plan != null && plan.isPremium && plan.isActivelyPaid) return false;
    final trial = cachedTrial;
    if (trial == null || !trial.trialUsed || trial.isTrialActive) return false;
    if (trial.showPlans != true) return false;
    final expiresAt = trial.trialExpiresAt;
    if (expiresAt == null || DateTime.now().isBefore(expiresAt)) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final shownFor = prefs.getString(_kTrialNoticeShownFor);
      return shownFor != expiresAt.toIso8601String();
    } catch (_) {
      return false; // Can't confirm we haven't shown it — don't risk repeating a popup on every launch.
    }
  }

  static Future<void> markTrialExpiryNoticeShown() async {
    final expiresAt = cachedTrial?.trialExpiresAt;
    if (expiresAt == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kTrialNoticeShownFor, expiresAt.toIso8601String());
    } catch (_) {}
  }

  // ── Locked-feature preview quota — N times per calendar day ─────────
  // Shared by both places that show a timed "real content, then lock"
  // preview (TimedLayerPreview for cards, the map-overlay layer gate in
  // dashboard_screen.dart) so the same daily-count logic isn't
  // duplicated in two files. Stored as "YYYY-MM-DD:count" per feature
  // code — a new day always starts back at 0, not carried over.
  static const _kPreviewQuotaPrefix = 'preview_quota_v2_';

  /// True (and consumes one use) if this feature's preview hasn't hit
  /// [dailyLimit] uses yet today; false if today's uses are used up.
  /// On any storage error, defaults to allowing the preview — a local-
  /// storage hiccup shouldn't lock a farmer out of a feature they're
  /// otherwise entitled to see.
  static Future<bool> consumePreviewQuota(String featureCode, {int dailyLimit = 3}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_kPreviewQuotaPrefix$featureCode';
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final stored = prefs.getString(key);
      var count = 0;
      if (stored != null) {
        final parts = stored.split(':');
        if (parts.length == 2 && parts[0] == today) {
          count = int.tryParse(parts[1]) ?? 0;
        }
        // else: stored date isn't today — count stays 0, a fresh day.
      }
      if (count >= dailyLimit) return false;
      await prefs.setString(key, '$today:${count + 1}');
      return true;
    } catch (_) {
      return true;
    }
  }

  // ── Promo Redeem — POST /api/subscription/start-trial/ ────────────
  // Login/register must NOT call this. The 1-year grant is applied only
  // when the farmer taps Redeem on a promo card. Empty JSON body.
  static Future<void> startPromoTrial() async {
    if (ApiService.accessToken == null || ApiService.accessToken!.isEmpty) {
      throw const SubscriptionApiException(
        'Please log in to redeem this offer.', statusCode: 401);
    }
    final url = '${AppEnv.apiBaseUrl}/api/subscription/start-trial/';
    debugPrint('[SubscriptionService] POST $url');
    final resp = await http.post(Uri.parse(url), headers: _authHeaders, body: '{}');
    debugPrint('[SubscriptionService] start-trial ${resp.statusCode}: ${resp.body}');
    final body = _safeJson(resp.body);
    if (resp.statusCode == 201) {
      await markPromoRedeemedLocally();
      return;
    }
    final msg = body['error']?.toString() ??
        body['message']?.toString() ??
        body['detail']?.toString();
    if (resp.statusCode == 409) {
      await markPromoRedeemedLocally();
      throw SubscriptionApiException(
        (msg != null && msg.isNotEmpty)
            ? msg
            : 'This offer is already active on this account.',
        statusCode: 409,
      );
    }
    if (resp.statusCode == 401) {
      throw const SubscriptionApiException(
        'Please log in to redeem this offer.', statusCode: 401);
    }
    throw SubscriptionApiException(
      (msg != null && msg.isNotEmpty) ? msg : 'Could not redeem this offer.',
      statusCode: resp.statusCode,
    );
  }

  // ── 3) POST /create-order/ — auth required ────────────────────────
  /// The only purchasable plan is Premium. Do not send free/trial/basic/standard.
  static Future<SubscriptionOrder> createOrder({
    required String planCode,
    required String billing,  // 'monthly' | 'annual'
  }) async {
    if (planCode != 'premium') {
      throw const SubscriptionApiException('Invalid plan_code. Use premium.');
    }
    if (billing != 'monthly' && billing != 'annual') {
      throw const SubscriptionApiException('Invalid billing. Use monthly or annual.');
    }
    final url = '$_base/create-order/';
    debugPrint('[SubscriptionService] POST $url  body={plan_code: $planCode, billing: $billing}');
    final resp = await http.post(Uri.parse(url),
        headers: _authHeaders,
        body: jsonEncode({'plan_code': planCode, 'billing': billing}));
    debugPrint('[SubscriptionService] create-order response ${resp.statusCode}: ${resp.body}');
    final body = _safeJson(resp.body);
    final orderRaw = body['order'];
    if (resp.statusCode == 201 && orderRaw is Map) {
      return SubscriptionOrder.fromJson(Map<String, dynamic>.from(orderRaw));
    }
    if (resp.statusCode == 401) {
      throw const SubscriptionApiException(
          'Session expired — please log in again.', statusCode: 401);
    }
    throw SubscriptionApiException(
        body['message']?.toString() ?? 'Could not start payment. Try again.',
        statusCode: resp.statusCode);
  }

  // ── 5) POST /verify/ — auth required. THIS is what actually unlocks
  // the plan — never trust the Razorpay SDK's own success callback alone.
  static Future<List<String>> verify({
    required String razorpayOrderId,
    required String razorpayPaymentId,
    required String razorpaySignature,
    required String planCode,
    required String billing,
  }) async {
    final url = '$_base/verify/';
    debugPrint('[SubscriptionService] POST $url  body={razorpay_order_id: $razorpayOrderId, '
        'razorpay_payment_id: $razorpayPaymentId, razorpay_signature: '
        '${razorpaySignature.isEmpty ? "(EMPTY!)" : "${razorpaySignature.substring(0, razorpaySignature.length.clamp(0, 12))}..."}, '
        'plan_code: $planCode, billing: $billing}');
    final resp = await http.post(Uri.parse(url),
        headers: _authHeaders,
        body: jsonEncode({
          'razorpay_order_id': razorpayOrderId,
          'razorpay_payment_id': razorpayPaymentId,
          'razorpay_signature': razorpaySignature,
          'plan_code': planCode,
          'billing': billing,
        }));
    debugPrint('[SubscriptionService] verify response ${resp.statusCode}: ${resp.body}');
    final body = _safeJson(resp.body);
    if (resp.statusCode == 200 && body['success'] == true) {
      // Deliberately NOT touching cachedFeatures here, even though this
      // response includes unlocked_features — per spec, the UI is only
      // ever allowed to treat a feature as unlocked once a GET /me/ call
      // says so. verify()'s only job is confirming the payment; /me/ is
      // the single source of truth for feature state. Callers still get
      // the unlocked_features list back (useful for success-screen copy
      // like "Standard unlocked: AI Chatbot, Pest Detection"), but it's
      // display-only here — it does not flip anything to "active" by
      // itself. The required fetchMe() call right after this is what
      // actually updates the cache.
      final unlocked = (body['unlocked_features'] as List?)?.map((e) => e.toString()).toList() ?? [];
      return unlocked;
    }
    throw SubscriptionApiException(
        body['message']?.toString() ?? 'Payment verification failed.', statusCode: resp.statusCode);
  }

  // ── Chat quota gate — POST /api/chatbot/message ────────────────────
  //
  // This does NOT return the actual AI reply — its own documented
  // example response is a stub ("Chatbot is unlocked. Message
  // received: ..."), separate from the real conversational chatbot
  // this app calls at the CropO chatbot backend. This endpoint's job is purely
  // quota enforcement: call it first, and only proceed to the real
  // chat backend if it doesn't come back with a quota/lock error.
  // Successful calls also refresh cachedChatUsage from the response's
  // own usage block, so the "X/Y used today" UI updates immediately
  // without a separate /me/ round-trip.
  static Future<void> checkChatQuota(String message) async {
    final url = '${AppEnv.apiBaseUrl}/api/chatbot/message';
    final resp = await http.post(Uri.parse(url),
        headers: _authHeaders, body: jsonEncode({'message': message}));
    debugPrint('[SubscriptionService] POST $url response ${resp.statusCode}: ${resp.body}');
    final body = _safeJson(resp.body);

    if (resp.statusCode == 200 && body['success'] == true) {
      final usage = body['usage'] as Map<String, dynamic>?;
      if (usage != null) {
        cachedChatUsage = ChatUsage(
          usedToday: (usage['used_today'] as num?)?.toInt() ?? cachedChatUsage?.usedToday ?? 0,
          limitPerDay: (usage['limit_per_day'] as num?)?.toInt(),
          resetsAt: cachedChatUsage?.resetsAt,
        );
      }
      return;
    }
    if (resp.statusCode == 429) {
      throw ChatQuotaExceededException(
        message: body['message']?.toString() ?? "You've used all your chats for today.",
        resetsAt: DateTime.tryParse(body['resets_at']?.toString() ?? ''),
        upgradeHintPlan: body['upgrade_hint_plan']?.toString(),
      );
    }
    throw SubscriptionApiException(
        body['message']?.toString() ?? 'Could not send message.',
        statusCode: resp.statusCode, requiredPlan: body['required_plan']?.toString());
  }

  // ── Farm report — generate within the free periodic quota ──────────
  // POST /api/farm-report/generate/
  static Future<Map<String, dynamic>> generateFarmReport({int rangeMonths = 1}) async {
    final resp = await http.post(Uri.parse('${AppEnv.apiBaseUrl}/api/farm-report/generate/'),
        headers: _authHeaders, body: jsonEncode({'range_months': rangeMonths}));
    final body = _safeJson(resp.body);
    if (resp.statusCode == 200 && body['success'] == true) {
      final usage = body['usage'];
      if (usage is Map) {
        cachedReportUsage = ReportUsage.fromJson(Map<String, dynamic>.from(usage));
      }
      final report = body['report'];
      return report is Map ? Map<String, dynamic>.from(report) : <String, dynamic>{};
    }
    if (resp.statusCode == 402) {
      throw ReportQuotaExceededException(
        payPerUseAvailable: body['pay_per_use_available'] == true,
        pricePaise: (body['price_paise'] as num?)?.toInt() ?? 0,
        periodResetsAt: DateTime.tryParse(body['period_resets_at']?.toString() ?? ''),
      );
    }
    if (resp.statusCode == 403) {
      throw SubscriptionApiException(
        body['message']?.toString() ??
            body['error']?.toString() ??
            'Pay for Premium to use this feature.',
        statusCode: 403,
        requiredPlan: body['required_plan']?.toString() ?? 'premium',
      );
    }
    throw SubscriptionApiException(
        body['message']?.toString() ?? 'Could not generate report.',
        statusCode: resp.statusCode, requiredPlan: body['required_plan']?.toString());
  }

  // ── Farm report — ₹5 pay-per-use, once the free slot is used ───────
  // POST /api/farm-report/create-order/
  static Future<SubscriptionOrder> createFarmReportOrder() async {
    final resp = await http.post(Uri.parse('${AppEnv.apiBaseUrl}/api/farm-report/create-order/'),
        headers: _authHeaders, body: jsonEncode({}));
    final body = _safeJson(resp.body);
    if (resp.statusCode == 201 && body['success'] == true) {
      final o = body['order'] as Map<String, dynamic>;
      // This endpoint's order has no plan_code/billing (it's a fixed-
      // price one-off product, not a plan) — fill those with placeholder
      // values the SubscriptionOrder model requires but this flow never
      // reads back out.
      return SubscriptionOrder.fromJson({...o, 'plan_code': 'farm_report', 'billing': 'one_time'});
    }
    throw SubscriptionApiException(
        body['message']?.toString() ?? 'Could not start payment.', statusCode: resp.statusCode);
  }

  // POST /api/farm-report/verify-and-generate/
  static Future<Map<String, dynamic>> verifyAndGenerateFarmReport({
    required String razorpayOrderId,
    required String razorpayPaymentId,
    required String razorpaySignature,
    int rangeMonths = 1,
  }) async {
    final resp = await http.post(Uri.parse('${AppEnv.apiBaseUrl}/api/farm-report/verify-and-generate/'),
        headers: _authHeaders,
        body: jsonEncode({
          'razorpay_order_id': razorpayOrderId,
          'razorpay_payment_id': razorpayPaymentId,
          'razorpay_signature': razorpaySignature,
          'range_months': rangeMonths,
        }));
    final body = _safeJson(resp.body);
    if (resp.statusCode == 200 && body['success'] == true) {
      final usage = body['usage'];
      if (usage is Map) {
        cachedReportUsage = ReportUsage.fromJson(Map<String, dynamic>.from(usage));
      }
      final report = body['report'];
      return report is Map ? Map<String, dynamic>.from(report) : <String, dynamic>{};
    }
    throw SubscriptionApiException(
        body['message']?.toString() ?? 'Payment verification failed.', statusCode: resp.statusCode);
  }

  // ── 6a) GET /features/<code>/ — auth required ─────────────────────
  static Future<({String status, String? requiredPlan})> checkFeature(String featureCode) async {
    final resp = await http.get(Uri.parse('$_base/features/$featureCode/'), headers: _authHeaders);
    final body = _safeJson(resp.body);
    if (resp.statusCode == 200 && body['success'] == true) {
      final status = body['status']?.toString() ?? 'locked';
      // Keep the cache in sync with this one-off check too.
      cachedFeatures = {...?cachedFeatures, featureCode: status};
      return (status: status, requiredPlan: body['required_plan']?.toString());
    }
    throw SubscriptionApiException(
        body['message']?.toString() ?? 'Could not check this feature.', statusCode: resp.statusCode);
  }

  // ── 6b) POST /features/<code>/try/ — auth required ────────────────
  static Future<Map<String, dynamic>> tryFeature(String featureCode, {String? message}) async {
    final resp = await http.post(Uri.parse('$_base/features/$featureCode/try/'),
        headers: _authHeaders,
        body: jsonEncode({if (message != null) 'message': message}));
    final body = _safeJson(resp.body);
    if (resp.statusCode == 200 && body['success'] == true) return body;
    if (resp.statusCode == 403) {
      throw SubscriptionApiException(
          body['message']?.toString() ?? 'This feature needs an upgrade.',
          statusCode: 403,
          requiredPlan: body['required_plan']?.toString());
    }
    throw SubscriptionApiException(
        body['message']?.toString() ?? 'Something went wrong.', statusCode: resp.statusCode);
  }

  static Map<String, dynamic> _safeJson(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {};
    } catch (_) {
      return {};
    }
  }
}

/// Which plan a given feature code needs — used to pre-select the right
/// plan card on the paywall before the backend's own check comes back,
/// and as a fallback if a feature check fails to return required_plan
/// for some reason. Mirrors the "Feature codes for UI locks" table in
/// the backend guide exactly.
const Map<String, String> kFeatureRequiredPlan = {
  'weather': 'free',
  'farm_diary': 'free',
  'todays_plan': 'free',
  'place_mark': 'free',
  'farm_report_limited': 'free',
  'measurement': 'free',
  'visualization_3d': 'free',
  'market_price_delayed': 'free',
  'market_price_live': 'free',
  'market_storage': 'free',
  'farm_report': 'premium',
  'irrigation': 'premium',
  'path_travel': 'premium',
  'field_score': 'premium',
  'pest_disease': 'premium',
  'ai_chatbot': 'premium',
  'nutrient_uptake': 'premium',
  'ai_scanner': 'premium',
  'fruit_counter': 'premium',
  'plant_level_intelligence': 'premium',
  'layer_growth': 'premium',
  'layer_water': 'premium',
  'layer_pest': 'premium',
  'layer_soil': 'premium',
  'blockchain_tracking': 'premium',
  'weather_hourly': 'premium',
  'weather_monthly': 'premium',
};

/// Paid checkout is Premium only. Retired codes never go to create-order.
String paywallPlanCode(String? _) => 'premium';

/// Plan tier order, lowest to highest — used to answer "is plan A at
/// least as good as plan B" (e.g. deciding whether a feature the
/// farmer's CURRENT plan includes should read as unlocked even while
/// looking at a higher-tier plan's card).
const List<String> kPlanTierOrder = ['free', 'basic', 'standard', 'premium'];

int planTierIndex(String code) {
  final i = kPlanTierOrder.indexOf(code);
  return i < 0 ? 0 : i;
}

/// Emoji + friendly display name per feature code — purely cosmetic, used
/// everywhere a feature needs to render as more than its raw snake_case
/// backend code.
const Map<String, ({String emoji, String label, String description})> kFeatureDisplay = {
  'weather':                  (emoji: '🌤️', label: 'Weather', description: 'Live local forecast for your field, updated through the day.'),
  'farm_diary':                (emoji: '📓', label: 'Farm Diary', description: 'Log every spray, irrigation, and field visit, with photos.'),
  'todays_plan':               (emoji: '📋', label: "Today's Plan", description: "AI-suggested tasks for today, based on your field's current state."),
  'place_mark':                (emoji: '📍', label: 'Place Mark', description: 'Pin wells, pumps, trees, and problem spots on your field map.'),
  'farm_report_limited':       (emoji: '📄', label: 'Farm Report (limited)', description: 'A basic summary report of your field — limited detail.'),
  'farm_report':               (emoji: '📄', label: 'Farm Report', description: 'Full downloadable report covering your field\'s complete history.'),
  'irrigation':                (emoji: '💧', label: 'Irrigation', description: 'Soil moisture and irrigation depth analysis for your field.'),
  'path_travel':               (emoji: '🚜', label: 'Path Travel', description: 'Track and replay the paths taken across your field.'),
  'field_score':               (emoji: '🏆', label: 'Field Score', description: 'One overall health score (0-100) summarizing your field\'s condition.'),
  'measurement':               (emoji: '📐', label: 'Measurement', description: 'Measure distances and areas directly on your field map.'),
  'visualization_3d':          (emoji: '🧊', label: '3D Farm View', description: 'Walk your field in an interactive 3D view.'),
  'market_price_delayed':      (emoji: '📈', label: 'Market Price', description: 'Mandi prices for your crops, updated a few times a day.'),
  'pest_disease':              (emoji: '🐛', label: 'Pest & Disease', description: 'AI-powered diagnosis of leaf, stem, and root problems from a photo.'),
  'ai_chatbot':                (emoji: '🤖', label: 'AI Chatbot', description: 'Ask farming questions any time and get instant AI answers.'),
  'nutrient_uptake':           (emoji: '🌱', label: 'Nutrient Uptake', description: 'N:P:K soil nutrient breakdown and a fertilizer calculator.'),
  'market_storage':            (emoji: '🏪', label: 'Market & Storage', description: 'Warehouse booking and storage tracking for your harvest.'),
  'market_price_live':         (emoji: '📈', label: 'Live Market Prices', description: 'Real-time mandi prices, updated continuously through the day.'),
  'ai_scanner':                (emoji: '📷', label: 'AI Scanner', description: 'Precision crop scanning powered by advanced AI vision.'),
  'fruit_counter':             (emoji: '🍎', label: 'Fruit Counter', description: 'Count fruit on the tree or vine automatically from your camera.'),
  'plant_level_intelligence':  (emoji: '🌱', label: 'Plant Intelligence', description: 'Individual plant-level health tracking across your field.'),
  'layer_growth':              (emoji: '🛰️', label: 'Growth Layer', description: 'Satellite-based crop growth (NDVI) map of your whole field.'),
  'layer_water':               (emoji: '💧', label: 'Water Layer', description: 'Pixel-by-pixel water status map across your entire field.'),
  'layer_pest':                (emoji: '🐛', label: 'Pest Layer', description: 'Pixel-by-pixel pest risk map across your entire field.'),
  'layer_soil':                (emoji: '🟤', label: 'Soil Layer', description: 'Pixel-by-pixel soil condition map across your entire field.'),
  'blockchain_tracking':       (emoji: '🔗', label: 'Blockchain Tracking', description: 'Tamper-proof batch history your buyers can independently check.'),
};

String featureEmoji(String code) => kFeatureDisplay[code]?.emoji ?? '✨';
String featureLabel(String code) => kFeatureDisplay[code]?.label ?? code.replaceAll('_', ' ');
String featureDescription(String code) => kFeatureDisplay[code]?.description ?? '';

/// 2-3 concrete reasons to unlock a specific locked feature — shown on
/// the locked-card/overlay UI so the empty space below "Unlock" makes
/// the case for upgrading, rather than just naming the feature and
/// leaving the rest of the screen blank. Falls back to the single-line
/// featureDescription() for any code not explicitly listed here.
const Map<String, List<String>> kFeatureBenefits = {
  'irrigation': [
    'See your exact soil moisture percentage, not a guess',
    'Get irrigation depth recommendations based on real field data',
    'Track how your water balance trends day to day',
  ],
  'pest_disease': [
    'AI-powered pest & disease detection from a photo',
    'Get a treatment recommendation instantly',
    'Catch problems before they spread across the field',
  ],
  'nutrient_uptake': [
    'Full N:P:K soil nutrient breakdown for your field',
    'A fertilizer calculator built from your real soil data',
    'Track nutrient levels across the season',
  ],
  'field_score': [
    'One overall health score for your whole field',
    'See exactly what is driving your score up or down',
  ],
  'ai_chatbot': [
    'Ask farming questions any time, in your own language',
    'Get answers grounded in your field\'s real data',
    'No waiting for someone else to reply',
  ],
  'market_storage': [
    'Book warehouse storage directly from the app',
    'Compare rates and availability across warehouses',
    'Track your stored produce in one place',
  ],
  'market_price_live': [
    'Real-time mandi prices, not delayed by a day',
    'See far more crops than the free price ticker',
  ],
  'fruit_counter': [
    'Automatic fruit counting straight from a photo or video',
    'Estimate yield before you even reach harvest',
  ],
  'layer_water': [
    'A pixel-by-pixel water status map of your entire field',
    'Spot dry or waterlogged zones instantly, not just an average',
  ],
  'layer_pest': [
    'A pixel-by-pixel pest risk map of your entire field',
    'Find exactly where a problem is starting, not just that one exists',
  ],
  'layer_growth': [
    'A satellite growth (NDVI) map of your whole field',
    'See which zones are thriving and which are falling behind',
  ],
  'layer_soil': [
    'A pixel-by-pixel soil condition map of your entire field',
  ],
  'farm_report': [
    'A full downloadable report of your field\'s complete history',
    'Share real data with buyers, banks, or advisors',
  ],
  'blockchain_tracking': [
    'Verify a batch\'s full supply-chain history on the blockchain',
    'Tamper-proof record — nobody can quietly edit it later',
    'Build buyer trust with data they can independently check',
  ],
  'weather_hourly': [
    'Hour-by-hour forecast, not just a daily summary',
    'Time spraying, irrigation, or harvest around the next few hours',
  ],
  'weather_monthly': [
    'Extended outlook beyond the coming week',
    'Plan ahead for a whole growing month, not just the next few days',
  ],
};

List<String> featureBenefits(String code) {
  final listed = kFeatureBenefits[code];
  if (listed != null && listed.isNotEmpty) return listed;
  final fallback = featureDescription(code);
  return fallback.isNotEmpty ? [fallback] : [];
}

/// Pastel theme per plan tier — used throughout the paywall so each plan
/// reads as visually distinct rather than four identical white cards.
class PlanTheme {
  final Color base;    // saturated accent — buttons, price text, icons
  final Color pastel;  // soft background tint for the card itself
  final Color deep;    // darker shade — gradient endpoints, text on pastel
  const PlanTheme({required this.base, required this.pastel, required this.deep});
}

const Map<String, PlanTheme> kPlanThemes = {
  'free':     PlanTheme(base: Color(0xFF66BB6A), pastel: Color(0xFFE8F5E9), deep: Color(0xFF2E7D32)),
  'basic':    PlanTheme(base: Color(0xFF42A5F5), pastel: Color(0xFFE3F2FD), deep: Color(0xFF1565C0)),
  'standard': PlanTheme(base: Color(0xFFFFA726), pastel: Color(0xFFFFF3E0), deep: Color(0xFFE65100)),
  'premium':  PlanTheme(base: Color(0xFFAB47BC), pastel: Color(0xFFF3E5F5), deep: Color(0xFF6A1B9A)),
};

PlanTheme themeForPlan(String code) => kPlanThemes[code] ?? kPlanThemes['free']!;

/// The 5 feature categories used to organize the "My Features" and
/// upgrade-sheet screens, so a farmer sees a handful of grouped
/// sections instead of a flat 21-item list.
class FeatureCategory {
  final String emoji;
  final String name;
  final List<String> features;
  const FeatureCategory(this.emoji, this.name, this.features);
}

const List<FeatureCategory> kFeatureCategories = [
  FeatureCategory('🌾', 'Farm Essentials', [
    'weather', 'farm_diary', 'todays_plan', 'place_mark', 'farm_report_limited', 'farm_report',
    'measurement', 'visualization_3d',
  ]),
  FeatureCategory('💧', 'Farm Operations', [
    'irrigation', 'path_travel', 'field_score',
  ]),
  FeatureCategory('📈', 'Market', [
    'market_price_delayed', 'market_storage', 'market_price_live',
  ]),
  FeatureCategory('🤖', 'AI Intelligence', [
    'pest_disease', 'ai_chatbot', 'nutrient_uptake',
  ]),
  FeatureCategory('🛰️', 'Precision Farming', [
    'ai_scanner', 'fruit_counter', 'plant_level_intelligence',
    'layer_growth', 'layer_water', 'layer_pest', 'layer_soil',
  ]),
];
