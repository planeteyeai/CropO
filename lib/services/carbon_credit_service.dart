import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  CARBON CREDIT SERVICE — rice water-saving (AWD) estimator
//
//  Honest scope: this produces an ESTIMATE for farmer awareness, not a
//  certified MRV (measurement/reporting/verification) figure. Real carbon
//  credit issuance for rice water management (e.g. under Verra VM0042/
//  AMS-III.AU-style or Gold Standard AWD methodologies) requires
//  third-party field verification, metered water records, and a
//  registered project — this calculator does not replace that.
//
//  Methodology, at a glance:
//    1. Baseline methane (CH4) emissions for continuously-flooded rice
//       are commonly cited in the ~200-300 kg CH4/ha/season range; this
//       uses 250 kg/ha/season as a round, commonly-referenced baseline.
//    2. Switching to Alternate Wetting & Drying (AWD) reduces CH4 by a
//       water-regime scaling factor — commonly-cited approximate
//       reductions are ~29% for a single mid-season drainage and ~45%
//       for multiple drainage cycles, broadly in line with published
//       IPCC-style water-regime scaling factors for rice cultivation.
//    3. CH4 reduced is converted to CO2-equivalent using a global warming
//       potential (GWP) of 28 (100-year, commonly used AR5 value).
//    4. tCO2e x a price-per-credit x the farmer's revenue share gives the
//       estimated payout. Both the price and revenue share are
//       farmer/operator-adjustable — this tool does not assert a live
//       market carbon price, since voluntary carbon market prices vary
//       significantly by project, buyer, and time.
// ═══════════════════════════════════════════════════════════════════════════

enum IrrigationPractice { continuousFlooding, singleAeration, multipleAeration }

extension IrrigationPracticeInfo on IrrigationPractice {
  String get label {
    switch (this) {
      case IrrigationPractice.continuousFlooding:
        return 'Continuous flooding (baseline)';
      case IrrigationPractice.singleAeration:
        return 'Single AWD drainage';
      case IrrigationPractice.multipleAeration:
        return 'Multiple AWD drainage cycles';
    }
  }

  String get description {
    switch (this) {
      case IrrigationPractice.continuousFlooding:
        return 'Field kept flooded through the season — the standard comparison point.';
      case IrrigationPractice.singleAeration:
        return 'Field allowed to dry out once around mid-season before re-flooding.';
      case IrrigationPractice.multipleAeration:
        return 'Field drained and re-flooded several times through the season.';
    }
  }

  /// Water-regime scaling factor relative to continuous flooding —
  /// commonly-cited approximate figures for AWD-style practices.
  double get scalingFactor {
    switch (this) {
      case IrrigationPractice.continuousFlooding:
        return 1.00;
      case IrrigationPractice.singleAeration:
        return 0.71;
      case IrrigationPractice.multipleAeration:
        return 0.55;
    }
  }

  /// Methane reduction versus continuous flooding, as a percentage.
  double get reductionPercent => (1 - scalingFactor) * 100;
}

class CarbonCreditEstimate {
  final IrrigationPractice practice;
  final double areaHectares;
  final double pricePerCreditInr;
  final double farmerSharePercent; // 0-100

  final double baselineKgCH4PerHaSeason;
  final double gwpMethane;

  final double kgCH4ReducedPerHa;
  final double kgCH4ReducedTotal;
  final double tCO2eTotal;
  final double grossValueInr;
  final double farmerRevenueInr;

  const CarbonCreditEstimate({
    required this.practice,
    required this.areaHectares,
    required this.pricePerCreditInr,
    required this.farmerSharePercent,
    required this.baselineKgCH4PerHaSeason,
    required this.gwpMethane,
    required this.kgCH4ReducedPerHa,
    required this.kgCH4ReducedTotal,
    required this.tCO2eTotal,
    required this.grossValueInr,
    required this.farmerRevenueInr,
  });

  double get reductionPercent => (1 - practice.scalingFactor) * 100;

  Map<String, dynamic> toJson() => {
    'practice': practice.index,
    'areaHectares': areaHectares,
    'pricePerCreditInr': pricePerCreditInr,
    'farmerSharePercent': farmerSharePercent,
    'baselineKgCH4PerHaSeason': baselineKgCH4PerHaSeason,
    'gwpMethane': gwpMethane,
    'kgCH4ReducedPerHa': kgCH4ReducedPerHa,
    'kgCH4ReducedTotal': kgCH4ReducedTotal,
    'tCO2eTotal': tCO2eTotal,
    'grossValueInr': grossValueInr,
    'farmerRevenueInr': farmerRevenueInr,
    'savedAt': DateTime.now().toIso8601String(),
  };

  static CarbonCreditEstimate? fromJson(Map<String, dynamic> j) {
    try {
      return CarbonCreditEstimate(
        practice: IrrigationPractice.values[(j['practice'] as num).toInt()],
        areaHectares: (j['areaHectares'] as num).toDouble(),
        pricePerCreditInr: (j['pricePerCreditInr'] as num).toDouble(),
        farmerSharePercent: (j['farmerSharePercent'] as num).toDouble(),
        baselineKgCH4PerHaSeason: (j['baselineKgCH4PerHaSeason'] as num).toDouble(),
        gwpMethane: (j['gwpMethane'] as num).toDouble(),
        kgCH4ReducedPerHa: (j['kgCH4ReducedPerHa'] as num).toDouble(),
        kgCH4ReducedTotal: (j['kgCH4ReducedTotal'] as num).toDouble(),
        tCO2eTotal: (j['tCO2eTotal'] as num).toDouble(),
        grossValueInr: (j['grossValueInr'] as num).toDouble(),
        farmerRevenueInr: (j['farmerRevenueInr'] as num).toDouble(),
      );
    } catch (_) {
      return null;
    }
  }
}

class CarbonCreditService {
  static const double defaultBaselineKgCH4PerHaSeason = 250.0;
  static const double defaultGwpMethane = 28.0;
  static const double defaultPricePerCreditInr = 800.0; // example only — see disclaimer
  static const double defaultFarmerSharePercent = 70.0;

  static CarbonCreditEstimate calculate({
    required IrrigationPractice practice,
    required double areaHectares,
    double pricePerCreditInr = defaultPricePerCreditInr,
    double farmerSharePercent = defaultFarmerSharePercent,
    double baselineKgCH4PerHaSeason = defaultBaselineKgCH4PerHaSeason,
    double gwpMethane = defaultGwpMethane,
  }) {
    final kgCH4ReducedPerHa = baselineKgCH4PerHaSeason * (1 - practice.scalingFactor);
    final kgCH4ReducedTotal = kgCH4ReducedPerHa * areaHectares;
    final tCO2eTotal = (kgCH4ReducedTotal * gwpMethane) / 1000.0;
    final grossValueInr = tCO2eTotal * pricePerCreditInr;
    final farmerRevenueInr = grossValueInr * (farmerSharePercent / 100.0);

    return CarbonCreditEstimate(
      practice: practice,
      areaHectares: areaHectares,
      pricePerCreditInr: pricePerCreditInr,
      farmerSharePercent: farmerSharePercent,
      baselineKgCH4PerHaSeason: baselineKgCH4PerHaSeason,
      gwpMethane: gwpMethane,
      kgCH4ReducedPerHa: kgCH4ReducedPerHa,
      kgCH4ReducedTotal: kgCH4ReducedTotal,
      tCO2eTotal: tCO2eTotal,
      grossValueInr: grossValueInr,
      farmerRevenueInr: farmerRevenueInr,
    );
  }

  static String _prefsKey(String fieldId) => 'carbon_credit_result_$fieldId';

  static Future<void> saveResult(String fieldId, CarbonCreditEstimate estimate) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey(fieldId), jsonEncode(estimate.toJson()));
  }

  static Future<CarbonCreditEstimate?> loadResult(String fieldId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey(fieldId));
      if (raw == null) return null;
      return CarbonCreditEstimate.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}
