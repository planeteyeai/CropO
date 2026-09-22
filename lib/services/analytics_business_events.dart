import 'analytics_service.dart';

/// CropO Business-Specific Analytics Events
/// Tracks farming, crop management, and agricultural activities
extension CropOBusinessAnalytics on AnalyticsService {
  
  // ═══════════════════════════════════════════════════════════════════════════
  // FARM MANAGEMENT
  // ═══════════════════════════════════════════════════════════════════════════

  static Future<void> logFarmSetup({
    required String farmId,
    required double farmSizeAcres,
    required String soilType,
    required List<String> cropTypes,
  }) async {
    await AnalyticsService.logCustomEvent('farm_setup', {
      'farm_id': farmId,
      'farm_size_acres': farmSizeAcres,
      'soil_type': soilType,
      'crop_types': cropTypes.join(','),
      'crop_count': cropTypes.length,
    });
  }

  static Future<void> logPlotAdded({
    required String plotId,
    required String cropType,
    required double plotSizeAcres,
    required String plantingMethod,
  }) async {
    await AnalyticsService.logCustomEvent('plot_added', {
      'plot_id': plotId,
      'crop_type': cropType,
      'plot_size_acres': plotSizeAcres,
      'planting_method': plantingMethod,
    });
  }

  static Future<void> logPlotEdited({
    required String plotId,
    required List<String> changedFields,
  }) async {
    await AnalyticsService.logCustomEvent('plot_edited', {
      'plot_id': plotId,
      'changed_fields': changedFields.join(','),
    });
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // CROP LIFECYCLE
  // ═══════════════════════════════════════════════════════════════════════════

  static Future<void> logSeedPlanted({
    required String plotId,
    required String cropType,
    required String seedVariety,
    required double quantityKg,
    required DateTime plantingDate,
  }) async {
    await AnalyticsService.logCustomEvent('seed_planted', {
      'plot_id': plotId,
      'crop_type': cropType,
      'seed_variety': seedVariety,
      'quantity_kg': quantityKg,
      'planting_date': plantingDate.toIso8601String(),
    });
  }

  static Future<void> logCropGrowthStage({
    required String plotId,
    required String cropType,
    required String growthStage, // germination, vegetative, flowering, fruiting, maturity
    required int daysSincePlanting,
  }) async {
    await AnalyticsService.logCustomEvent('crop_growth_stage', {
      'plot_id': plotId,
      'crop_type': cropType,
      'growth_stage': growthStage,
      'days_since_planting': daysSincePlanting,
    });
  }

  static Future<void> logHarvest({
    required String plotId,
    required String cropType,
    required double harvestedQuantityKg,
    required double expectedYieldKg,
    required int daysSincePlanting,
  }) async {
    final yieldEfficiency = (harvestedQuantityKg / expectedYieldKg * 100).round();
    
    await AnalyticsService.logCustomEvent('harvest', {
      'plot_id': plotId,
      'crop_type': cropType,
      'harvested_quantity_kg': harvestedQuantityKg,
      'expected_yield_kg': expectedYieldKg,
      'yield_efficiency_percent': yieldEfficiency,
      'days_since_planting': daysSincePlanting,
    });
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // FARMING ACTIVITIES
  // ═══════════════════════════════════════════════════════════════════════════

  static Future<void> logIrrigation({
    required String plotId,
    required String irrigationType, // sprinkler, drip, flood
    required double waterLiters,
    required int durationMinutes,
  }) async {
    await AnalyticsService.logCustomEvent('irrigation', {
      'plot_id': plotId,
      'irrigation_type': irrigationType,
      'water_liters': waterLiters,
      'duration_minutes': durationMinutes,
    });
  }

  static Future<void> logFertilizerApplication({
    required String plotId,
    required String fertilizerType,
    required double quantityKg,
    required String applicationMethod,
    required String nutrientType, // NPK, organic, micronutrients
  }) async {
    await AnalyticsService.logCustomEvent('fertilizer_application', {
      'plot_id': plotId,
      'fertilizer_type': fertilizerType,
      'quantity_kg': quantityKg,
      'application_method': applicationMethod,
      'nutrient_type': nutrientType,
    });
  }

  static Future<void> logPestControl({
    required String plotId,
    required String pestType,
    required String treatmentType, // chemical, organic, biological
    required String pesticide,
    required double costINR,
  }) async {
    await AnalyticsService.logCustomEvent('pest_control', {
      'plot_id': plotId,
      'pest_type': pestType,
      'treatment_type': treatmentType,
      'pesticide': pesticide,
      'cost_inr': costINR,
    });
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // AI & TECHNOLOGY USAGE
  // ═══════════════════════════════════════════════════════════════════════════

  static Future<void> logAiScanUsed({
    required String scanType, // disease, pest, soil, crop_health
    required String result,
    required double confidence,
    required bool actionTaken,
  }) async {
    await AnalyticsService.logCustomEvent('ai_scan_used', {
      'scan_type': scanType,
      'result': result,
      'confidence': confidence,
      'action_taken': actionTaken,
    });
  }

  static Future<void> logAiRecommendationReceived({
    required String recommendationType, // fertilizer, irrigation, pest_control, harvest_timing
    required String recommendation,
    required double confidence,
    required bool implemented,
  }) async {
    await AnalyticsService.logCustomEvent('ai_recommendation_received', {
      'recommendation_type': recommendationType,
      'recommendation': recommendation,
      'confidence': confidence,
      'implemented': implemented,
    });
  }

  static Future<void> logWeatherAlertReceived({
    required String alertType, // rain, drought, frost, storm
    required String severity, // low, medium, high, critical
    required bool actionTaken,
  }) async {
    await AnalyticsService.logCustomEvent('weather_alert_received', {
      'alert_type': alertType,
      'severity': severity,
      'action_taken': actionTaken,
    });
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // MARKETPLACE & TRADING
  // ═══════════════════════════════════════════════════════════════════════════

  static Future<void> logMarketPriceCheck({
    required String cropType,
    required String marketLocation,
    required double pricePerKg,
    required String priceSource, // mandi, wholesale, retail
  }) async {
    await AnalyticsService.logCustomEvent('market_price_check', {
      'crop_type': cropType,
      'market_location': marketLocation,
      'price_per_kg': pricePerKg,
      'price_source': priceSource,
    });
  }

  static Future<void> logCropListed({
    required String cropType,
    required double quantityKg,
    required double pricePerKg,
    required String listingType, // direct_sale, auction, contract
  }) async {
    await AnalyticsService.logCustomEvent('crop_listed', {
      'crop_type': cropType,
      'quantity_kg': quantityKg,
      'price_per_kg': pricePerKg,
      'listing_type': listingType,
      'total_value': quantityKg * pricePerKg,
    });
  }

  static Future<void> logCropSold({
    required String cropType,
    required double quantityKg,
    required double finalPricePerKg,
    required double originalPricePerKg,
    required String buyerType, // wholesaler, retailer, consumer, government
    required String saleChannel, // app, mandi, direct
  }) async {
    final priceChangePercent = ((finalPricePerKg - originalPricePerKg) / originalPricePerKg * 100).round();
    
    await AnalyticsService.logCustomEvent('crop_sold', {
      'crop_type': cropType,
      'quantity_kg': quantityKg,
      'final_price_per_kg': finalPricePerKg,
      'original_price_per_kg': originalPricePerKg,
      'price_change_percent': priceChangePercent,
      'buyer_type': buyerType,
      'sale_channel': saleChannel,
      'total_revenue': quantityKg * finalPricePerKg,
    });
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // LOGISTICS & STORAGE
  // ═══════════════════════════════════════════════════════════════════════════

  static Future<void> logWarehouseBooking({
    required String warehouseId,
    required String cropType,
    required double quantityKg,
    required int storageDurationDays,
    required double costINR,
  }) async {
    await AnalyticsService.logCustomEvent('warehouse_booking', {
      'warehouse_id': warehouseId,
      'crop_type': cropType,
      'quantity_kg': quantityKg,
      'storage_duration_days': storageDurationDays,
      'cost_inr': costINR,
      'cost_per_kg_per_day': costINR / (quantityKg * storageDurationDays),
    });
  }

  static Future<void> logLogisticsBooked({
    required String transportType, // truck, tempo, tractor
    required String fromLocation,
    required String toLocation,
    required double distanceKm,
    required double costINR,
    required double loadWeightKg,
  }) async {
    await AnalyticsService.logCustomEvent('logistics_booked', {
      'transport_type': transportType,
      'from_location': fromLocation,
      'to_location': toLocation,
      'distance_km': distanceKm,
      'cost_inr': costINR,
      'load_weight_kg': loadWeightKg,
      'cost_per_km': costINR / distanceKm,
      'cost_per_kg': costINR / loadWeightKg,
    });
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // FINANCIAL TRACKING
  // ═══════════════════════════════════════════════════════════════════════════

  static Future<void> logExpenseAdded({
    required String expenseCategory, // seeds, fertilizer, pesticide, labor, fuel, equipment
    required double amountINR,
    required String paymentMethod,
    required String plotId,
  }) async {
    await AnalyticsService.logCustomEvent('expense_added', {
      'expense_category': expenseCategory,
      'amount_inr': amountINR,
      'payment_method': paymentMethod,
      'plot_id': plotId,
    });
  }

  static Future<void> logProfitCalculated({
    required String plotId,
    required String cropType,
    required double totalRevenue,
    required double totalExpenses,
    required double profitMarginPercent,
    required int cropCycleDays,
  }) async {
    await AnalyticsService.logCustomEvent('profit_calculated', {
      'plot_id': plotId,
      'crop_type': cropType,
      'total_revenue': totalRevenue,
      'total_expenses': totalExpenses,
      'net_profit': totalRevenue - totalExpenses,
      'profit_margin_percent': profitMarginPercent,
      'crop_cycle_days': cropCycleDays,
      'daily_profit': (totalRevenue - totalExpenses) / cropCycleDays,
    });
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // SOCIAL & COMMUNITY
  // ═══════════════════════════════════════════════════════════════════════════

  static Future<void> logCommunityPostCreated({
    required String postType, // question, tip, success_story, problem
    required String cropType,
    required List<String> tags,
  }) async {
    await AnalyticsService.logCustomEvent('community_post_created', {
      'post_type': postType,
      'crop_type': cropType,
      'tags': tags.join(','),
      'tag_count': tags.length,
    });
  }

  static Future<void> logExpertConsultation({
    required String expertType, // agronomist, entomologist, soil_scientist
    required String consultationType, // chat, video_call, field_visit
    required String cropType,
    required double costINR,
    required int durationMinutes,
  }) async {
    await AnalyticsService.logCustomEvent('expert_consultation', {
      'expert_type': expertType,
      'consultation_type': consultationType,
      'crop_type': cropType,
      'cost_inr': costINR,
      'duration_minutes': durationMinutes,
    });
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // SUSTAINABILITY & CARBON CREDITS
  // ═══════════════════════════════════════════════════════════════════════════

  static Future<void> logCarbonCreditEarned({
    required String activityType, // organic_farming, water_conservation, renewable_energy
    required double creditAmount,
    required double carbonReductionKg,
    required double revenueINR,
  }) async {
    await AnalyticsService.logCustomEvent('carbon_credit_earned', {
      'activity_type': activityType,
      'credit_amount': creditAmount,
      'carbon_reduction_kg': carbonReductionKg,
      'revenue_inr': revenueINR,
      'price_per_credit': revenueINR / creditAmount,
    });
  }

  static Future<void> logSustainablePracticeAdopted({
    required String practiceType, // drip_irrigation, integrated_pest_management, crop_rotation
    required String plotId,
    required double implementationCost,
    required double expectedSavingsPerYear,
  }) async {
    await AnalyticsService.logCustomEvent('sustainable_practice_adopted', {
      'practice_type': practiceType,
      'plot_id': plotId,
      'implementation_cost': implementationCost,
      'expected_savings_per_year': expectedSavingsPerYear,
      'payback_period_months': (implementationCost / (expectedSavingsPerYear / 12)).round(),
    });
  }
}