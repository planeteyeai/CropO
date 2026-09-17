/// Converts a soil-nutrient deficit into a fertilizer product + rough
/// quantity/cost estimate.
///
/// WORTH READING BEFORE TRUSTING THE NUMBERS: this is a general-guidance
/// calculation, not a substitute for a proper Soil Health Card or a local
/// agricultural officer's recommendation. Two things are genuinely solid
/// here — which fertilizer supplies which nutrient (Urea/DAP/MOP nutrient
/// content is a standardized, well-known fact) — and two things are
/// necessarily approximate: the exact quantity needed (converting a soil
/// test's mg/kg reading into a field application rate depends on soil
/// bulk density, crop, growth stage, and prior fertilizer history — this
/// uses a commonly-cited simplified conversion, not a precise formula)
/// and the price (fertilizer prices vary by region/season/dealer; Urea's
/// price is government-regulated and relatively stable, DAP/MOP are
/// market-linked). Both are clearly labeled as estimates in the UI this
/// feeds — never present as exact figures.
class FertilizerAdvisor {
  // Reference retail prices — approximate, as of this app's last
  // knowledge update. These WILL drift over time and vary regionally;
  // kept as named constants specifically so they're easy to find and
  // update rather than buried in a calculation.
  static const double _ureaPricePerBag = 266.50;   // 45kg bag, govt-regulated MRP
  static const double _dapPricePerBag  = 1350.0;   // 50kg bag, approximate market price
  static const double _mopPricePerBag  = 1700.0;   // 50kg bag, approximate market price

  static const double _ureaBagKg = 45.0;
  static const double _dapBagKg  = 50.0;
  static const double _mopBagKg  = 50.0;

  /// Always-visible reference pricing for the 3 products, regardless of
  /// whether any nutrient is currently deficient — lets a farmer see
  /// baseline rates any time, not just when a recommendation appears.
  static final List<ReferencePrice> referencePrices = [
    const ReferencePrice(product: 'Urea', pricePerBag: _ureaPricePerBag, bagSizeKg: _ureaBagKg),
    const ReferencePrice(product: 'DAP',  pricePerBag: _dapPricePerBag,  bagSizeKg: _dapBagKg),
    const ReferencePrice(product: 'MOP',  pricePerBag: _mopPricePerBag,  bagSizeKg: _mopBagKg),
  ];

  /// Parses this app's area display format ("12.5 Ac" or "450 m²") into
  /// hectares for the dosage calculation. Falls back to 1 ha if the
  /// string can't be parsed, rather than crashing on an unexpected format.
  static double parseAreaHectares(String areaText) {
    final match = RegExp(r'[\d.]+').firstMatch(areaText);
    final n = match != null ? (double.tryParse(match.group(0)!) ?? 1.0) : 1.0;
    if (areaText.toLowerCase().contains('m²') || areaText.toLowerCase().contains('sqm')) {
      return n / 10000.0;
    }
    return n * 0.404686; // acres -> hectares
  }

  /// [currentMgKg]/[targetMinMgKg] come straight from the soil dashboard's
  /// existing values — no new data source, just a calculation on top of
  /// what's already measured and displayed there.
  static FertilizerRecommendation? recommend({
    required String nutrient, // 'Nitrogen' | 'Phosphorus' | 'Potassium'
    required double currentMgKg,
    required double targetMinMgKg,
    required double areaHectares,
  }) {
    if (currentMgKg >= targetMinMgKg) return null; // already at/above target — nothing to recommend

    final deficitMgKg = targetMinMgKg - currentMgKg;
    // Commonly-cited simplified conversion: ~2.24 kg/ha of a nutrient per
    // 1 mg/kg (ppm) deficit in the topsoil layer, based on a standard
    // bulk-density assumption. A real, if approximate, agronomy
    // shorthand — not a precise formula for this specific field.
    final nutrientDeficitKgHa = deficitMgKg * 2.24;
    return _productFor(nutrient, nutrientDeficitKgHa * areaHectares);
  }

  /// For the other NPK calculator (insights_screen.dart) — that one lets
  /// the farmer set a direct kg/ha application target for one nutrient
  /// and scales the other two to match the field's own ratio, so there's
  /// no soil-test-mg/kg deficit to convert here — [targetKgHa] IS already
  /// the field application rate. Skips the 2.24 conversion [recommend]
  /// uses, since that conversion is specifically for turning a soil-test
  /// reading into a field rate — this input already is one.
  static FertilizerRecommendation? costForTargetRate({
    required String nutrient,
    required double targetKgHa,
    required double areaHectares,
  }) {
    if (targetKgHa <= 0) return null;
    return _productFor(nutrient, targetKgHa * areaHectares);
  }

  static FertilizerRecommendation? _productFor(String nutrient, double totalNutrientKgNeeded) {
    String product; double contentFraction; double bagKg; double pricePerBag;
    switch (nutrient) {
      case 'Nitrogen':
        product = 'Urea'; contentFraction = 0.46; bagKg = _ureaBagKg; pricePerBag = _ureaPricePerBag;
        break;
      case 'Phosphorus':
        product = 'DAP'; contentFraction = 0.46; bagKg = _dapBagKg; pricePerBag = _dapPricePerBag;
        break;
      case 'Potassium':
        product = 'MOP'; contentFraction = 0.60; bagKg = _mopBagKg; pricePerBag = _mopPricePerBag;
        break;
      default:
        return null;
    }

    final productKgNeeded = totalNutrientKgNeeded / contentFraction;
    final bagsNeeded = productKgNeeded / bagKg;
    final estimatedCost = bagsNeeded * pricePerBag;

    return FertilizerRecommendation(
      nutrient: nutrient,
      product: product,
      productKgNeeded: productKgNeeded,
      bagsNeeded: bagsNeeded,
      bagSizeKg: bagKg,
      pricePerBag: pricePerBag,
      estimatedCostMin: estimatedCost * 0.85, // ±15% band, reflecting real price variation
      estimatedCostMax: estimatedCost * 1.15,
    );
  }
}

class ReferencePrice {
  final String product;
  final double pricePerBag;
  final double bagSizeKg;
  const ReferencePrice({required this.product, required this.pricePerBag, required this.bagSizeKg});
}

class FertilizerRecommendation {
  final String nutrient;
  final String product;
  final double productKgNeeded;
  final double bagsNeeded;
  final double bagSizeKg;
  final double pricePerBag;
  final double estimatedCostMin;
  final double estimatedCostMax;

  const FertilizerRecommendation({
    required this.nutrient,
    required this.product,
    required this.productKgNeeded,
    required this.bagsNeeded,
    required this.bagSizeKg,
    required this.pricePerBag,
    required this.estimatedCostMin,
    required this.estimatedCostMax,
  });

  String get quantityLabel =>
      '${productKgNeeded.toStringAsFixed(1)} kg (~${bagsNeeded.ceil()} × ${bagSizeKg.toStringAsFixed(0)}kg bags)';

  String get costLabel =>
      '₹${estimatedCostMin.round()} – ₹${estimatedCostMax.round()}';

  String get perBagLabel => '₹${pricePerBag.toStringAsFixed(2)} / ${bagSizeKg.toStringAsFixed(0)}kg bag';
}
