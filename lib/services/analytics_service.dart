import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// CropO Analytics Service
/// Every event is automatically enriched with:
///   - state / district / village   (set once after login/registration)
///   - user_id                      (Firebase + event param)
///   - user_type                    (farmer, wholesaler, warehouse_manager)
///   - platform                     (android / ios)
///   - timestamp
///
/// Firebase Dashboard segments:
///   Analytics → User Properties → filter by user_state / user_district / user_village
class AnalyticsService {
  static final FirebaseAnalytics _analytics = FirebaseAnalytics.instance;
  static final FirebaseAnalyticsObserver observer =
      FirebaseAnalyticsObserver(analytics: _analytics);

  // ── Cached user context ──────────────────────────────────────────────────
  static String? _userId;
  static String? _userState;
  static String? _userDistrict;
  static String? _userVillage;
  static String? _userType;    // farmer | wholesaler | warehouse_manager

  // ── SharedPreferences keys ───────────────────────────────────────────────
  static const _kInstallDate        = 'analytics_install_date';
  static const _kLastSessionDate    = 'analytics_last_session_date';
  static const _kTotalSessions      = 'analytics_total_sessions';
  static const _kUserId             = 'analytics_user_id';
  static const _kUserState          = 'analytics_user_state';
  static const _kUserDistrict       = 'analytics_user_district';
  static const _kUserVillage        = 'analytics_user_village';
  static const _kUserType           = 'analytics_user_type';

  // ════════════════════════════════════════════════════════════════════════
  // INITIALIZE — call once after Firebase.initializeApp()
  // ════════════════════════════════════════════════════════════════════════

  /// Call with no args on cold start to restore persisted context.
  /// Call with full args after login/registration to set + persist context.
  static Future<void> initialize({
    String? userId,
    String? state,
    String? district,
    String? village,
    String? userType,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    // Restore or update cached values
    _userId      = userId      ?? prefs.getString(_kUserId);
    _userState   = state       ?? prefs.getString(_kUserState);
    _userDistrict= district    ?? prefs.getString(_kUserDistrict);
    _userVillage = village     ?? prefs.getString(_kUserVillage);
    _userType    = userType    ?? prefs.getString(_kUserType);

    // Persist any newly-provided values
    if (userId   != null) await prefs.setString(_kUserId,       userId);
    if (state    != null) await prefs.setString(_kUserState,    state);
    if (district != null) await prefs.setString(_kUserDistrict, district);
    if (village  != null) await prefs.setString(_kUserVillage,  village);
    if (userType != null) await prefs.setString(_kUserType,     userType);

    // Mark install date once
    if (!prefs.containsKey(_kInstallDate)) {
      await prefs.setString(_kInstallDate, DateTime.now().toIso8601String());
    }

    // Push to Firebase user properties — drives ALL dashboard segments
    if (_userId      != null) await _analytics.setUserId(id: _userId);
    if (_userState   != null) await _analytics.setUserProperty(name: 'user_state',    value: _userState);
    if (_userDistrict!= null) await _analytics.setUserProperty(name: 'user_district', value: _userDistrict);
    if (_userVillage != null) await _analytics.setUserProperty(name: 'user_village',  value: _userVillage);
    if (_userType    != null) await _analytics.setUserProperty(name: 'user_type',     value: _userType);
  }

  // ════════════════════════════════════════════════════════════════════════
  // CORE HELPER — every event gets location context automatically
  // ════════════════════════════════════════════════════════════════════════

  static Future<void> _logEvent(String name, Map<String, Object> params) async {
    try {
      await _analytics.logEvent(
        name: name,
        parameters: <String, Object>{
          ...params,
          if (_userState    != null) 'state':     _userState!,
          if (_userDistrict != null) 'district':  _userDistrict!,
          if (_userVillage  != null) 'village':   _userVillage!,
          if (_userId       != null) 'uid':       _userId!,
          if (_userType     != null) 'user_type': _userType!,
          'ts': DateTime.now().millisecondsSinceEpoch,
        },
      );
    } catch (_) {
      // Never crash the app over analytics
    }
  }

  /// Public version for use in extension methods (business events)
  static Future<void> logCustomEvent(String name, Map<String, Object> params) =>
      _logEvent(name, params);

  // ════════════════════════════════════════════════════════════════════════
  // ── APP ─────────────────────────────────────────────────────────────────
  // ════════════════════════════════════════════════════════════════════════

  static Future<void> logAppFirstOpen() async {
    await _logEvent('first_open', {'platform': 'android'});
  }

  static Future<void> logAppUpdate({
    required String oldVersion,
    required String newVersion,
  }) async {
    await _logEvent('app_update', {
      'old_version': oldVersion,
      'new_version': newVersion,
    });
  }

  static Future<void> logAppRemove() async {
    await _logEvent('app_remove', {});
  }

  // ════════════════════════════════════════════════════════════════════════
  // ── USER ─────────────────────────────────────────────────────────────────
  // ════════════════════════════════════════════════════════════════════════

  /// Call after successful registration — sets full user context.
  static Future<void> logSignUp({
    required String method,
    required String userId,
    required String state,
    required String district,
    required String village,
    String userType = 'farmer',
    String? farmSize,
  }) async {
    // Initialize with full location context
    await initialize(
      userId: userId,
      state: state,
      district: district,
      village: village,
      userType: userType,
    );

    await _analytics.logSignUp(signUpMethod: method);
    await _logEvent('sign_up', {
      'method': method,
      'state': state,
      'district': district,
      'village': village,
      'user_type': userType,
      if (farmSize != null) 'farm_size': farmSize,
    });
  }

  /// Call after successful login — restores location context from prefs.
  static Future<void> logLogin({
    required String method,
    required String userId,
    String? state,
    String? district,
    String? village,
    String userType = 'farmer',
  }) async {
    await initialize(
      userId: userId,
      state: state,
      district: district,
      village: village,
      userType: userType,
    );

    final prefs = await SharedPreferences.getInstance();
    final installDateStr = prefs.getString(_kInstallDate);
    final lastSessionStr = prefs.getString(_kLastSessionDate);
    final totalSessions  = (prefs.getInt(_kTotalSessions) ?? 0) + 1;

    await prefs.setInt(_kTotalSessions, totalSessions);
    await prefs.setString(_kLastSessionDate, DateTime.now().toIso8601String());

    final daysSinceInstall = installDateStr != null
        ? DateTime.now().difference(DateTime.parse(installDateStr)).inDays
        : 0;

    final daysSinceLastSession = lastSessionStr != null
        ? DateTime.now().difference(DateTime.parse(lastSessionStr)).inDays
        : 0;

    await _analytics.logLogin(loginMethod: method);
    await _logEvent('login', {
      'method': method,
      'state': _userState ?? state ?? '',
      'district': _userDistrict ?? district ?? '',
      'village': _userVillage ?? village ?? '',
      'total_sessions': totalSessions,
      'days_since_install': daysSinceInstall,
      'days_since_last_session': daysSinceLastSession,
      'is_returning': daysSinceLastSession > 0,
    });
  }

  static Future<void> logLogout() async {
    await _logEvent('logout', {
      'state': _userState ?? '',
      'district': _userDistrict ?? '',
    });
    // Clear in-memory context but keep prefs (needed on next login)
    _userId = null;
    await _analytics.setUserId(id: null);
  }

  static Future<void> logProfileComplete({
    required String userType,
  }) async {
    if (userType != _userType) {
      await initialize(userType: userType);
    }
    await _logEvent('profile_complete', {'user_type': userType});
  }

  static Future<void> logAccountDelete({required String reason}) async {
    await _logEvent('account_delete', {'reason': reason});
  }

  // ════════════════════════════════════════════════════════════════════════
  // ── ENGAGEMENT ───────────────────────────────────────────────────────────
  // ════════════════════════════════════════════════════════════════════════

  static Future<void> logSessionStart() async {
    await _analytics.logAppOpen();
    await _logEvent('session_start', {
      'state': _userState ?? '',
      'district': _userDistrict ?? '',
    });
  }

  static Future<void> logScreenView({
    required String screenName,
    String? screenClass,
  }) async {
    await _analytics.logScreenView(
      screenName: screenName,
      screenClass: screenClass,
    );
    // screen_view is automatically enriched with state/district/village
    // via the user properties — no need to duplicate in event params
  }

  static Future<void> logFeatureOpen({required String featureName}) async {
    await _logEvent('feature_open', {'feature_name': featureName});
  }

  static Future<void> logFeatureStart({
    required String featureName,
    Map<String, Object>? context,
  }) async {
    await _logEvent('feature_start', {
      'feature_name': featureName,
      ...?context,
    });
  }

  static Future<void> logFeatureComplete({
    required String featureName,
    required int durationMs,
    Map<String, Object>? result,
  }) async {
    await _logEvent('feature_complete', {
      'feature_name': featureName,
      'duration_ms': durationMs,
      ...?result,
    });
  }

  static Future<void> logFeatureError({
    required String featureName,
    required String errorType,
    String? errorMessage,
  }) async {
    await _logEvent('feature_error', {
      'feature_name': featureName,
      'error_type': errorType,
      if (errorMessage != null) 'error_message': errorMessage,
    });
  }

  // ════════════════════════════════════════════════════════════════════════
  // ── CONVERSION ───────────────────────────────────────────────────────────
  // ════════════════════════════════════════════════════════════════════════

  static Future<void> logViewItem({
    required String itemId,
    required String itemName,
    required String category,
    double? value,
  }) async {
    await _analytics.logViewItem(items: [
      AnalyticsEventItem(
        itemId: itemId,
        itemName: itemName,
        itemCategory: category,
        price: value,
      ),
    ]);
    await _logEvent('view_item', {
      'item_id': itemId,
      'item_name': itemName,
      'category': category,
      if (value != null) 'value': value,
    });
  }

  static Future<void> logAddToCart({
    required String itemId,
    required String itemName,
    required double value,
    int quantity = 1,
  }) async {
    await _analytics.logAddToCart(
      items: [
        AnalyticsEventItem(
          itemId: itemId,
          itemName: itemName,
          itemCategory: 'crop_product',
          quantity: quantity,
          price: value,
        ),
      ],
      value: value,
      currency: 'INR',
    );
    await _logEvent('add_to_cart', {
      'item_id': itemId,
      'item_name': itemName,
      'value': value,
      'quantity': quantity,
    });
  }

  static Future<void> logBeginCheckout({required double value}) async {
    await _analytics.logBeginCheckout(value: value, currency: 'INR');
    await _logEvent('begin_checkout', {'value': value});
  }

  static Future<void> logPurchase({
    required String transactionId,
    required double value,
    required List<Map<String, dynamic>> items,
  }) async {
    await _analytics.logPurchase(
      transactionId: transactionId,
      value: value,
      currency: 'INR',
    );
    await _logEvent('purchase', {
      'transaction_id': transactionId,
      'value': value,
      'items_count': items.length,
    });
  }

  static Future<void> logSubscriptionStart({
    required String planName,
    required double value,
    required String duration,
  }) async {
    await _logEvent('subscription_start', {
      'plan_name': planName,
      'value': value,
      'duration': duration,
    });
  }

  static Future<void> logSubscriptionCancel({
    required String planName,
    required String reason,
  }) async {
    await _logEvent('subscription_cancel', {
      'plan_name': planName,
      'reason': reason,
    });
  }

  // ════════════════════════════════════════════════════════════════════════
  // ── RETENTION ────────────────────────────────────────────────────────────
  // ════════════════════════════════════════════════════════════════════════

  /// Call once per session after login — tracks DAU/WAU/MAU per region.
  static Future<void> logActiveUser() async {
    final prefs = await SharedPreferences.getInstance();
    final installDateStr = prefs.getString(_kInstallDate);
    final daysSinceInstall = installDateStr != null
        ? DateTime.now().difference(DateTime.parse(installDateStr)).inDays
        : 0;

    await _logEvent('active_user', {
      'state': _userState ?? '',
      'district': _userDistrict ?? '',
      'village': _userVillage ?? '',
      'days_since_install': daysSinceInstall,
      'total_sessions': prefs.getInt(_kTotalSessions) ?? 1,
    });
  }

  /// Call when app is opened and last session was > 0 days ago.
  static Future<void> logReturningUser() async {
    final prefs = await SharedPreferences.getInstance();
    final lastSessionStr = prefs.getString(_kLastSessionDate);
    final daysSinceLastSession = lastSessionStr != null
        ? DateTime.now().difference(DateTime.parse(lastSessionStr)).inDays
        : 0;

    await _logEvent('returning_user', {
      'state': _userState ?? '',
      'district': _userDistrict ?? '',
      'village': _userVillage ?? '',
      'days_since_last_session': daysSinceLastSession,
    });
  }

  static Future<void> logEngagementTime({required int timeSpentMs}) async {
    if (timeSpentMs < 5000) return; // ignore sub-5s
    await _logEvent('engagement_time', {
      'time_spent_ms': timeSpentMs,
      'time_spent_seconds': timeSpentMs ~/ 1000,
      'state': _userState ?? '',
      'district': _userDistrict ?? '',
    });
  }

  // ════════════════════════════════════════════════════════════════════════
  // ── NOTIFICATION ─────────────────────────────────────────────────────────
  // ════════════════════════════════════════════════════════════════════════

  static Future<void> logNotificationReceive({
    required String notificationType,
    String campaignId = '',
  }) async {
    await _logEvent('notification_receive', {
      'notification_type': notificationType,
      'campaign_id': campaignId,
    });
  }

  static Future<void> logNotificationOpen({
    required String notificationType,
    String campaignId = '',
  }) async {
    await _logEvent('notification_open', {
      'notification_type': notificationType,
      'campaign_id': campaignId,
    });
  }

  // ════════════════════════════════════════════════════════════════════════
  // ── SEARCH ───────────────────────────────────────────────────────────────
  // ════════════════════════════════════════════════════════════════════════

  static Future<void> logSearch({
    required String searchTerm,
    required String category,
    int? resultsCount,
  }) async {
    await _analytics.logSearch(searchTerm: searchTerm);
    await _logEvent('search', {
      'search_term': searchTerm,
      'category': category,
      if (resultsCount != null) 'results_count': resultsCount,
    });
  }

  static Future<void> logSearchResultSelect({
    required String searchTerm,
    required String selectedItemId,
    required int position,
  }) async {
    await _logEvent('search_result_select', {
      'search_term': searchTerm,
      'selected_item_id': selectedItemId,
      'position': position,
    });
  }

  // ════════════════════════════════════════════════════════════════════════
  // ── ERROR ────────────────────────────────────────────────────────────────
  // ════════════════════════════════════════════════════════════════════════

  static Future<void> logAppError({
    required String errorType,
    required String errorMessage,
    String? stackTrace,
  }) async {
    await _logEvent('app_error', {
      'error_type': errorType,
      'error_message': errorMessage,
      if (stackTrace != null) 'stack_trace': stackTrace,
    });
  }

  static Future<void> logApiError({
    required String endpoint,
    required int statusCode,
    required String errorMessage,
  }) async {
    await _logEvent('api_error', {
      'endpoint': endpoint,
      'status_code': statusCode,
      'error_message': errorMessage,
    });
  }

  static Future<void> logValidationError({
    required String field,
    required String errorType,
    String? value,
  }) async {
    await _logEvent('validation_error', {
      'field': field,
      'error_type': errorType,
      if (value != null) 'attempted_value': value,
    });
  }
}
