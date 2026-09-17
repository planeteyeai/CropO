// Crop suggestion for plots with no crop registered yet.
//
// WORTH READING BEFORE TRUSTING THE OUTPUT: this scores common
// Maharashtra/Indian crops against three real, defensible factors —
// current soil pH and N/P/K levels (already tracked for every field),
// and the current agricultural season (Kharif/Rabi/Zaid, standard for
// India). It does NOT factor in "most grown crop in this area" — that
// needs regional crop-statistics data this app doesn't have access to.
// Leaving that out rather than fabricating a plausible-sounding number.
// This is a general-guidance shortlist, not a substitute for a local
// agricultural officer's recommendation for this specific plot.

import 'dart:math';
import '../constants/app_constants.dart';

enum Season { kharif, rabi, zaid }

class CropSuggestion {
  final String name;
  final String reason;
  final double score; // 0-1, relative fit among the candidates considered
  const CropSuggestion({required this.name, required this.reason, required this.score});
}

class _CropRule {
  final String name;
  final List<Season> seasons;
  final double phMin, phMax;
  final bool fixesNitrogen; // legumes — suit low-N soil well as a corrective crop
  final bool highNNeed;
  final bool highKNeed;
  const _CropRule({
    required this.name,
    required this.seasons,
    required this.phMin,
    required this.phMax,
    this.fixesNitrogen = false,
    this.highNNeed = false,
    this.highKNeed = false,
  });
}

class CropSuggestionService {
  static Season currentSeason([DateTime? now]) {
    final month = (now ?? DateTime.now()).month;
    if (month >= 6 && month <= 10) return Season.kharif;   // Jun-Oct
    if (month >= 11 || month <= 3) return Season.rabi;      // Nov-Mar
    return Season.zaid;                                      // Apr-May
  }

  static final List<_CropRule> _rules = [
    const _CropRule(name: 'Cotton',    seasons: [Season.kharif], phMin: 6.0, phMax: 8.0, highNNeed: true),
    const _CropRule(name: 'Soybean',   seasons: [Season.kharif], phMin: 6.0, phMax: 7.5, fixesNitrogen: true),
    const _CropRule(name: 'Tur (Pigeon Pea)', seasons: [Season.kharif], phMin: 5.0, phMax: 7.5, fixesNitrogen: true),
    const _CropRule(name: 'Groundnut', seasons: [Season.kharif, Season.zaid], phMin: 5.5, phMax: 7.0, fixesNitrogen: true),
    const _CropRule(name: 'Maize',     seasons: [Season.kharif, Season.rabi], phMin: 5.8, phMax: 7.5, highNNeed: true),
    const _CropRule(name: 'Bajra',     seasons: [Season.kharif], phMin: 6.5, phMax: 8.5),
    const _CropRule(name: 'Wheat',     seasons: [Season.rabi],   phMin: 6.0, phMax: 7.5, highNNeed: true),
    const _CropRule(name: 'Gram (Chana)', seasons: [Season.rabi], phMin: 6.0, phMax: 7.5, fixesNitrogen: true),
    const _CropRule(name: 'Sunflower', seasons: [Season.rabi, Season.zaid], phMin: 6.0, phMax: 8.5),
    const _CropRule(name: 'Safflower', seasons: [Season.rabi],   phMin: 6.0, phMax: 8.5),
    const _CropRule(name: 'Sugarcane', seasons: [Season.kharif, Season.rabi, Season.zaid], phMin: 6.0, phMax: 7.5, highNNeed: true, highKNeed: true),
    const _CropRule(name: 'Onion',     seasons: [Season.rabi, Season.zaid], phMin: 6.0, phMax: 7.0),
  ];

  /// Returns the top [count] crop suggestions for this soil profile and
  /// the current season. Each includes a plain-language reason so the
  /// farmer can see *why*, not just a bare name.
  static List<CropSuggestion> suggest(SoilData soil, {int count = 3, DateTime? now}) {
    final season = currentSeason(now);
    final scored = <CropSuggestion>[];

    for (final rule in _rules) {
      if (!rule.seasons.contains(season)) continue;

      var score = 0.5; // baseline for a season-appropriate crop
      final reasons = <String>[];

      // pH fit
      if (soil.ph >= rule.phMin && soil.ph <= rule.phMax) {
        score += 0.25;
        reasons.add('pH ${soil.ph.toStringAsFixed(1)} suits this crop');
      } else {
        final off = soil.ph < rule.phMin ? rule.phMin - soil.ph : soil.ph - rule.phMax;
        score -= min(0.3, off * 0.15);
      }

      // Nitrogen fit — low-N soil favors a nitrogen-fixing legume as a
      // corrective choice; high-N-need crops are penalized on low-N soil.
      const lowN = 200.0; // matches the existing soil dashboard's own threshold
      if (soil.nitrogen < lowN) {
        if (rule.fixesNitrogen) {
          score += 0.2;
          reasons.add('improves low nitrogen naturally (nitrogen-fixing)');
        } else if (rule.highNNeed) {
          score -= 0.15;
        }
      } else if (rule.highNNeed) {
        score += 0.1;
        reasons.add('soil nitrogen supports this crop\'s needs');
      }

      // Potassium fit for high-K-need crops
      const goodK = 160.0; // matches the existing soil dashboard's own threshold
      if (rule.highKNeed && soil.potassium >= goodK) {
        score += 0.1;
        reasons.add('potassium level supports this crop');
      }

      if (reasons.isEmpty) reasons.add('season-appropriate for right now');

      scored.add(CropSuggestion(
        name: rule.name,
        reason: reasons.join(' · '),
        score: score.clamp(0.0, 1.0),
      ));
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(count).toList();
  }

  static String seasonLabel(Season s) {
    switch (s) {
      case Season.kharif: return 'Kharif (monsoon season)';
      case Season.rabi:   return 'Rabi (winter season)';
      case Season.zaid:   return 'Zaid (summer season)';
    }
  }
}
