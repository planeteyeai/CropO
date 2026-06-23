import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';

/// Central analytics service for CropO.
/// Wraps Firebase Analytics + Crashlytics.
class AnalyticsService {
  AnalyticsService._();
  static final AnalyticsService instance = AnalyticsService._();

  final _analytics = FirebaseAnalytics.instance;
  FirebaseAnalyticsObserver get observer =>
      FirebaseAnalyticsObserver(analytics: _analytics);

  // ─── User Identity ────────────────────────────────────────────────────────

  Future<void> setUser({required int farmerId, String? region}) async {
    await _analytics.setUserId(id: farmerId.toString());
    if (region != null) {
      await _analytics.setUserProperty(name: 'region', value: region);
    }
  }

  // ─── Screen Tracking ──────────────────────────────────────────────────────

  Future<void> logScreen(String screenName) async {
    await _analytics.logScreenView(screenName: screenName);
  }

  // ─── App Lifecycle ────────────────────────────────────────────────────────

  Future<void> logAppOpen() => _analytics.logAppOpen();

  Future<void> logLogin({required String method}) =>
      _analytics.logLogin(loginMethod: method);

  Future<void> logSignUp({required String method}) =>
      _analytics.logSignUp(signUpMethod: method);

  // ─── Farm Events ──────────────────────────────────────────────────────────

  Future<void> logPlotAdded({
    required String cropType,
    required String irrigationType,
    required String state,
    required String district,
    String? taluka,
    String? village,
  }) async {
    await _analytics.logEvent(
      name: 'plot_added',
      parameters: {
        'crop_type': cropType,
        'irrigation_type': irrigationType,
        'state': state,
        'district': district,
        if (taluka != null) 'taluka': taluka,
        if (village != null) 'village': village,
      },
    );
  }

  Future<void> logPlotDeleted({required String cropType}) async {
    await _analytics.logEvent(
      name: 'plot_deleted',
      parameters: {'crop_type': cropType},
    );
  }

  Future<void> logCropSelected({required String cropType}) async {
    await _analytics.logEvent(
      name: 'crop_selected',
      parameters: {'crop_type': cropType},
    );
  }

  Future<void> logPlotViewed({required String cropType}) async {
    await _analytics.logEvent(
      name: 'plot_viewed',
      parameters: {'crop_type': cropType},
    );
  }

  // ─── AI / Feature Usage ───────────────────────────────────────────────────

  Future<void> logAiScanUsed({required String cropType}) async {
    await _analytics.logEvent(
      name: 'ai_scan_used',
      parameters: {'crop_type': cropType},
    );
  }

  Future<void> logChatbotOpened() async {
    await _analytics.logEvent(name: 'chatbot_opened');
  }

  Future<void> logAiRecommendationViewed({required String category}) async {
    await _analytics.logEvent(
      name: 'ai_recommendation_viewed',
      parameters: {'category': category},
    );
  }

  Future<void> logWeatherAlertViewed() async {
    await _analytics.logEvent(name: 'weather_alert_viewed');
  }

  Future<void> logInsightsOpened({required String cropType}) async {
    await _analytics.logEvent(
      name: 'insights_opened',
      parameters: {'crop_type': cropType},
    );
  }

  // ─── Market / Storage / Logistics ─────────────────────────────────────────

  Future<void> logMarketViewed() async {
    await _analytics.logEvent(name: 'market_screen_viewed');
  }

  Future<void> logWarehouseBooked({required String warehouseId}) async {
    await _analytics.logEvent(
      name: 'warehouse_booked',
      parameters: {'warehouse_id': warehouseId},
    );
  }

  Future<void> logLogisticsRequested() async {
    await _analytics.logEvent(name: 'logistics_requested');
  }

  // ─── Language ─────────────────────────────────────────────────────────────

  Future<void> logLanguageChanged({required String languageCode}) async {
    await _analytics.logEvent(
      name: 'language_changed',
      parameters: {'language_code': languageCode},
    );
  }

  // ─── Streaks ──────────────────────────────────────────────────────────────

  Future<void> logStreakMilestone({required int days}) async {
    await _analytics.logEvent(
      name: 'streak_milestone',
      parameters: {'streak_days': days},
    );
  }

  // ─── Errors / Crashes ─────────────────────────────────────────────────────

  Future<void> recordError(dynamic error, StackTrace? stack,
      {String? reason}) async {
    await FirebaseCrashlytics.instance
        .recordError(error, stack, reason: reason, fatal: false);
  }

  Future<void> setFarmerIdForCrashlytics(int farmerId) async {
    await FirebaseCrashlytics.instance.setUserIdentifier(farmerId.toString());
  }
}
