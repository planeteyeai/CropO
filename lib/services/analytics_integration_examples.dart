/// CropO Analytics Integration Examples
/// 
/// This file shows how to integrate analytics throughout your app.
/// Copy these patterns and integrate them into your existing screens and services.

import 'analytics_service.dart';
import 'analytics_business_events.dart';

/// Example: User Registration & Authentication Analytics
class UserAnalyticsExample {
  
  // When user signs up
  static Future<void> onUserSignUp({
    required String method, // 'phone', 'email', 'google'
    required String userId,
    required String state,
    required String district,
    required String village,
    String? farmSize,
    String userType = 'farmer',
  }) async {
    // Log the signup event
    await AnalyticsService.logSignUp(
      method: method,
      userId: userId,
      state: state,
      district: district,
      village: village,
      userType: userType,
      farmSize: farmSize,
    );
  }

  // When user logs in
  static Future<void> onUserLogin({
    required String method,
    required String userId,
    required String state,
    required String district,  
    required String village,
  }) async {
    // Re-initialize with user data
    await AnalyticsService.logLogin(
      method: method,
      userId: userId,
      state: state,
      district: district,
      village: village,
      userType: 'farmer',
    );
    await AnalyticsService.logSessionStart();
  }

  // When user completes profile
  static Future<void> onProfileComplete({
    required String userType, // 'farmer', 'wholesaler', 'warehouse_manager'
  }) async {
    await AnalyticsService.logProfileComplete(userType: userType);
  }
}

/// Example: Screen Navigation Analytics  
class ScreenAnalyticsExample {
  
  // Call this in initState() of each screen
  static Future<void> trackScreenView(String screenName) async {
    await AnalyticsService.logScreenView(
      screenName: screenName,
      screenClass: 'CropOScreen',
    );
  }
  
  // Example usage in your screens:
  // 
  // @override
  // void initState() {
  //   super.initState();
  //   ScreenAnalyticsExample.trackScreenView('dashboard');
  // }
}

/// Example: Farm Management Analytics
class FarmAnalyticsExample {
  
  // When user adds a new plot
  static Future<void> onPlotAdded({
    required String plotId,
    required String cropType,
    required double plotSizeAcres,
    required String plantingMethod,
  }) async {
    await CropOBusinessAnalytics.logPlotAdded(
      plotId: plotId,
      cropType: cropType,
      plotSizeAcres: plotSizeAcres,
      plantingMethod: plantingMethod,
    );
    
    await AnalyticsService.logFeatureComplete(
      featureName: 'add_plot',
      durationMs: 0, // You can track actual duration
      result: {
        'success': true,
        'crop_type': cropType,
      },
    );
  }

  // When user plants seeds
  static Future<void> onSeedPlanted({
    required String plotId,
    required String cropType,
    required String seedVariety,
    required double quantityKg,
  }) async {
    await CropOBusinessAnalytics.logSeedPlanted(
      plotId: plotId,
      cropType: cropType,
      seedVariety: seedVariety,
      quantityKg: quantityKg,
      plantingDate: DateTime.now(),
    );
  }

  // When user harvests crop
  static Future<void> onHarvest({
    required String plotId,
    required String cropType,
    required double harvestedQuantityKg,
    required double expectedYieldKg,
    required int daysSincePlanting,
  }) async {
    await CropOBusinessAnalytics.logHarvest(
      plotId: plotId,
      cropType: cropType,
      harvestedQuantityKg: harvestedQuantityKg,
      expectedYieldKg: expectedYieldKg,
      daysSincePlanting: daysSincePlanting,
    );
  }
}

/// Example: AI Features Analytics
class AIAnalyticsExample {
  
  // When user uses AI crop scanning
  static Future<void> onAIScanUsed({
    required String scanType,
    required String result,
    required double confidence,
    required bool actionTaken,
  }) async {
    await AnalyticsService.logFeatureStart(
      featureName: 'ai_scan',
      context: {'scan_type': scanType},
    );
    
    await CropOBusinessAnalytics.logAiScanUsed(
      scanType: scanType,
      result: result,
      confidence: confidence,
      actionTaken: actionTaken,
    );
    
    await AnalyticsService.logFeatureComplete(
      featureName: 'ai_scan',
      durationMs: 0,
      result: {
        'scan_type': scanType,
        'confidence': confidence,
        'success': true,
      },
    );
  }

  // When AI gives recommendations
  static Future<void> onAIRecommendation({
    required String recommendationType,
    required String recommendation,
    required double confidence,
    required bool implemented,
  }) async {
    await CropOBusinessAnalytics.logAiRecommendationReceived(
      recommendationType: recommendationType,
      recommendation: recommendation,
      confidence: confidence,
      implemented: implemented,
    );
  }
}

/// Example: Marketplace Analytics
class MarketplaceAnalyticsExample {
  
  // When user checks market prices
  static Future<void> onMarketPriceCheck({
    required String cropType,
    required String marketLocation,
    required double pricePerKg,
  }) async {
    await CropOBusinessAnalytics.logMarketPriceCheck(
      cropType: cropType,
      marketLocation: marketLocation,
      pricePerKg: pricePerKg,
      priceSource: 'mandi',
    );
  }

  // When user sells crops
  static Future<void> onCropSold({
    required String cropType,
    required double quantityKg,
    required double finalPricePerKg,
    required double originalPricePerKg,
    required String buyerType,
  }) async {
    await CropOBusinessAnalytics.logCropSold(
      cropType: cropType,
      quantityKg: quantityKg,
      finalPricePerKg: finalPricePerKg,
      originalPricePerKg: originalPricePerKg,
      buyerType: buyerType,
      saleChannel: 'app',
    );

    // Also log as a conversion event
    await AnalyticsService.logPurchase(
      transactionId: 'crop_${DateTime.now().millisecondsSinceEpoch}',
      value: quantityKg * finalPricePerKg,
      items: [{
        'item_id': cropType,
        'item_name': cropType,
        'quantity': quantityKg,
        'price': finalPricePerKg,
      }],
    );
  }
}

/// Example: Error Tracking Analytics
class ErrorAnalyticsExample {
  
  // When API calls fail
  static Future<void> onApiError({
    required String endpoint,
    required int statusCode,
    required String errorMessage,
  }) async {
    await AnalyticsService.logApiError(
      endpoint: endpoint,
      statusCode: statusCode,
      errorMessage: errorMessage,
    );
  }

  // When app crashes or has errors
  static Future<void> onAppError({
    required String errorType,
    required String errorMessage,
    String? stackTrace,
  }) async {
    await AnalyticsService.logAppError(
      errorType: errorType,
      errorMessage: errorMessage,
      stackTrace: stackTrace,
    );
  }

  // When form validation fails
  static Future<void> onValidationError({
    required String field,
    required String errorType,
    String? value,
  }) async {
    await AnalyticsService.logValidationError(
      field: field,
      errorType: errorType,
      value: value,
    );
  }
}

/// Example: Subscription Analytics
class SubscriptionAnalyticsExample {
  
  // When user starts subscription
  static Future<void> onSubscriptionStart({
    required String planName,
    required double value,
    required String duration,
  }) async {
    await AnalyticsService.logSubscriptionStart(
      planName: planName,
      value: value,
      duration: duration,
    );
  }

  // When user cancels subscription
  static Future<void> onSubscriptionCancel({
    required String planName,
    required String reason,
  }) async {
    await AnalyticsService.logSubscriptionCancel(
      planName: planName,
      reason: reason,
    );
  }
}

/// Example: Search Analytics
class SearchAnalyticsExample {
  
  // When user searches
  static Future<void> onSearch({
    required String searchTerm,
    required String category,
    required int resultsCount,
  }) async {
    await AnalyticsService.logSearch(
      searchTerm: searchTerm,
      category: category,
      resultsCount: resultsCount,
    );
  }

  // When user selects search result
  static Future<void> onSearchResultSelect({
    required String searchTerm,
    required String selectedItemId,
    required int position,
  }) async {
    await AnalyticsService.logSearchResultSelect(
      searchTerm: searchTerm,
      selectedItemId: selectedItemId,
      position: position,
    );
  }
}

/// Example: Feature Usage Analytics
class FeatureAnalyticsExample {
  
  // Track feature usage with timing
  static DateTime? _featureStartTime;
  
  static Future<void> onFeatureStart(String featureName) async {
    _featureStartTime = DateTime.now();
    await AnalyticsService.logFeatureStart(featureName: featureName);
  }
  
  static Future<void> onFeatureComplete(
    String featureName, {
    Map<String, Object>? result,
  }) async {
    final duration = _featureStartTime != null 
        ? DateTime.now().difference(_featureStartTime!).inMilliseconds
        : 0;
    
    await AnalyticsService.logFeatureComplete(
      featureName: featureName,
      durationMs: duration,
      result: result,
    );
  }
  
  static Future<void> onFeatureError({
    required String featureName,
    required String errorType,
    String? errorMessage,
  }) async {
    await AnalyticsService.logFeatureError(
      featureName: featureName,
      errorType: errorType,
      errorMessage: errorMessage,
    );
  }
}

/// Integration Guide:
/// 
/// 1. Copy these patterns into your existing code
/// 2. Call the appropriate analytics methods when events happen
/// 3. Make sure to initialize AnalyticsService with user location data
/// 4. Track screen views in initState() of each screen
/// 5. Track feature usage with start/complete/error patterns
/// 6. Track business events specific to farming activities
/// 7. Track errors for debugging and improvement
/// 
/// Your Firebase Analytics dashboard will show:
/// - User segmentation by State/District/Village
/// - Feature usage patterns across regions
/// - Conversion funnels for key activities
/// - Error rates and crash analytics
/// - Business metrics for farming operations