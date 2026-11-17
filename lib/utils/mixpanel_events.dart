import 'package:cropo/services/mixpanel_service.dart';

/// Central place to define and track all Mixpanel events
/// Use these methods wherever you need to track user actions
class MixpanelEvents {
  static final _mixpanel = MixpanelService();

  // === AUTHENTICATION EVENTS ===

  static Future<void> trackUserSignup({
    required String userId,
    required String email,
    required String phoneNumber,
    String? farmerType,
    String? region,
  }) async {
    await _mixpanel.identifyUser(
      userId: userId,
      email: email,
      phoneNumber: phoneNumber,
      userName: email,
      additionalProperties: {
        'Farmer Type': farmerType,
        'Region': region,
        'Sign Up Source': 'App',
      },
    );

    await _mixpanel.trackRegistration(
      userId: userId,
      email: email,
      registrationType: farmerType ?? 'Unknown',
    );
  }

  static Future<void> trackUserLogin({
    required String userId,
    String? loginMethod,
  }) async {
    await _mixpanel.trackLogin(
      userId: userId,
      loginMethod: loginMethod ?? 'Email',
    );
  }

  static Future<void> trackLogout({
    required String userId,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'User Logout',
      properties: {'User ID': userId},
    );
  }

  // === PLOT MANAGEMENT EVENTS ===

  static Future<void> trackPlotAddition({
    required String plotId,
    required String plotName,
    required String cropType,
    required double areaInHectares,
    required String soilType,
  }) async {
    await _mixpanel.trackPlotCreated(
      plotId: plotId,
      plotName: plotName,
      cropType: cropType,
      area: areaInHectares,
    );

    await _mixpanel.trackEvent(
      eventName: 'Plot Setup Completed',
      properties: {
        'Plot ID': plotId,
        'Area (hectares)': areaInHectares,
        'Soil Type': soilType,
        'Crop': cropType,
      },
    );
  }

  static Future<void> trackPlotEdit({
    required String plotId,
    required String editType,
    Map<String, dynamic>? details,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Plot Edited',
      properties: {
        'Plot ID': plotId,
        'Edit Type': editType, // e.g., "crop_changed", "area_updated"
        ...?details,
      },
    );
  }

  static Future<void> trackPlotDeleted({
    required String plotId,
    required String plotName,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Plot Deleted',
      properties: {
        'Plot ID': plotId,
        'Plot Name': plotName,
      },
    );
  }

  // === FARM DIARY EVENTS ===

  static Future<void> trackDiaryEntryCreated({
    required String plotId,
    required String entryType, // e.g., "irrigation", "spraying", "harvesting"
    Map<String, dynamic>? entryData,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Diary Entry Created',
      properties: {
        'Plot ID': plotId,
        'Entry Type': entryType,
        ...?entryData,
      },
    );
  }

  // === WEATHER & ALERTS EVENTS ===

  static Future<void> trackWeatherAlert({
    required String alertType, // e.g., "heavy_rain", "frost", "heat_wave"
    required String plotId,
    String? severity,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Weather Alert Received',
      properties: {
        'Alert Type': alertType,
        'Plot ID': plotId,
        'Severity': severity,
      },
    );
  }

  static Future<void> trackWeatherAlertAction({
    required String alertType,
    required String action, // e.g., "viewed", "dismissed", "acted_on"
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Weather Alert Action',
      properties: {
        'Alert Type': alertType,
        'Action': action,
      },
    );
  }

  // === AI FEATURES EVENTS ===

  static Future<void> trackAIScanUsed({
    required String scanType, // e.g., "disease_detection", "soil_analysis"
    required String plotId,
    String? result,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'AI Scan Used',
      properties: {
        'Scan Type': scanType,
        'Plot ID': plotId,
        'Result': result,
      },
    );
  }

  static Future<void> trackChatbotInteraction({
    required String questionCategory, // e.g., "disease", "irrigation", "market"
    String? questionText,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Chatbot Interaction',
      properties: {
        'Question Category': questionCategory,
        'Question': questionText,
      },
    );
  }

  // === MARKET & PAYMENTS EVENTS ===

  static Future<void> trackMarketPriceViewed({
    required String cropName,
    String? market,
    double? price,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Market Price Viewed',
      properties: {
        'Crop': cropName,
        'Market': market,
        'Price': price,
      },
    );
  }

  static Future<void> trackPaymentInitiated({
    required String paymentType, // e.g., "subscription", "feature_unlock"
    required double amount,
    required String currency,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Payment Initiated',
      properties: {
        'Payment Type': paymentType,
        'Amount': amount,
        'Currency': currency,
      },
    );
  }

  static Future<void> trackPaymentCompleted({
    required String paymentType,
    required double amount,
    required String currency,
    String? paymentMethod, // e.g., "razorpay", "wallet"
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Payment Completed',
      properties: {
        'Payment Type': paymentType,
        'Amount': amount,
        'Currency': currency,
        'Payment Method': paymentMethod,
      },
    );
  }

  static Future<void> trackPaymentFailed({
    required String paymentType,
    required String reason,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Payment Failed',
      properties: {
        'Payment Type': paymentType,
        'Reason': reason,
      },
    );
  }

  // === OFFER & PROMOTION EVENTS ===

  static Future<void> trackOfferViewed({
    required String offerId,
    required String offerName,
    required double discount,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Offer Viewed',
      properties: {
        'Offer ID': offerId,
        'Offer Name': offerName,
        'Discount': discount,
      },
    );
  }

  static Future<void> trackOfferClaimed({
    required String offerId,
    required String offerName,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Offer Claimed',
      properties: {
        'Offer ID': offerId,
        'Offer Name': offerName,
      },
    );
  }

  // === SCREEN NAVIGATION EVENTS ===

  static Future<void> trackScreenViewed({
    required String screenName,
    Map<String, dynamic>? screenProperties,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Screen Viewed',
      properties: {
        'Screen Name': screenName,
        ...?screenProperties,
      },
    );
  }

  // === FORM EVENTS ===

  static Future<void> trackFormError({
    required String formName,
    required String fieldName,
    required String errorMessage,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Form Error',
      properties: {
        'Form Name': formName,
        'Field Name': fieldName,
        'Error Message': errorMessage,
      },
    );
  }

  // === ENGAGEMENT EVENTS ===

  static Future<void> trackFeatureUsed({
    required String featureName,
    String? featureCategory,
    Map<String, dynamic>? additionalData,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'Feature Used',
      properties: {
        'Feature Name': featureName,
        'Feature Category': featureCategory,
        ...?additionalData,
      },
    );
  }

  // === ERROR & DEBUG EVENTS ===

  static Future<void> trackError({
    required String errorType,
    required String errorMessage,
    String? stackTrace,
  }) async {
    await _mixpanel.trackEvent(
      eventName: 'App Error',
      properties: {
        'Error Type': errorType,
        'Error Message': errorMessage,
        'Stack Trace': stackTrace,
      },
    );
  }

  // === UTILITY METHODS ===

  /// Call this when user logs out to clear Mixpanel data
  static Future<void> clearUserData() async {
    await _mixpanel.clearUser();
  }

  /// Manually flush pending events (optional - auto flush happens periodically)
  static Future<void> flushEvents() async {
    await _mixpanel.flush();
  }
}
