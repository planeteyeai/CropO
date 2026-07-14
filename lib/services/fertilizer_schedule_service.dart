import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;

/// Loads the bundled 148-crop micronutrient scheduling database
/// (assets/data/micronutrient_schedule.json — sourced from ICAR/IARI/FAO/IPNI-
/// derived agronomy references) and provides fast crop lookups plus a
/// compact text block for grounding an LLM prompt.
///
/// This is the authoritative reference data. It is deliberately combined
/// with — not substituted for — the model's own agronomic knowledge: the
/// dataset gives exact doses/timings/sources for the 148 crops it covers,
/// while the model fills gaps (crops not in the list, mixing with the
/// farm's live soil-sensor readings, phrasing advice naturally, answering
/// follow-up questions).
class FertilizerScheduleService {
  FertilizerScheduleService._();

  static Map<String, dynamic>? _data;
  static Map<String, dynamic>? _crops;

  /// Loads the JSON asset once and caches it in memory for the app's
  /// lifetime. Safe to call repeatedly — subsequent calls are free.
  static Future<void> _ensureLoaded() async {
    if (_data != null) return;
    try {
      final raw = await rootBundle.loadString('assets/data/micronutrient_schedule.json');
      _data = jsonDecode(raw) as Map<String, dynamic>;
      _crops = _data!['crops'] as Map<String, dynamic>;
    } catch (_) {
      // Asset missing or malformed — fail soft. Callers get an empty
      // lookup and the chatbot falls back to the model's own knowledge.
      _data = {};
      _crops = {};
    }
  }

  /// Best-effort match of a farm's crop name (e.g. "Tomato", "wheat crop",
  /// "Bhindi") against the dataset's crop keys. Tries exact match first,
  /// then substring match in both directions, so minor naming differences
  /// between what's stored on the field and the dataset's crop names don't
  /// cause a total miss.
  static Future<Map<String, dynamic>?> lookup(String cropName) async {
    await _ensureLoaded();
    if (_crops == null || _crops!.isEmpty) return null;
    final needle = cropName.trim().toLowerCase();
    if (needle.isEmpty) return null;

    if (_crops!.containsKey(needle)) return _crops![needle] as Map<String, dynamic>;

    for (final key in _crops!.keys) {
      if (key == needle) continue;
      if (key.contains(needle) || needle.contains(key)) {
        return _crops![key] as Map<String, dynamic>;
      }
    }
    // Common alias handling for a few frequently-mismatched names.
    const aliases = {
      'bhindi': 'okra (bhindi)',
      'ladyfinger': 'okra (bhindi)',
      'brinjal': 'brinjal (eggplant)',
      'eggplant': 'brinjal (eggplant)',
      'moong': 'green gram (moong)',
      'tur': 'arhar (tur / pigeon pea)',
      'pigeon pea': 'arhar (tur / pigeon pea)',
      'jowar': 'jowar (sorghum)',
      'bajra': 'bajra (pearl millet)',
      'ragi': 'ragi (finger millet)',
    };
    final aliasKey = aliases[needle];
    if (aliasKey != null && _crops!.containsKey(aliasKey)) {
      return _crops![aliasKey] as Map<String, dynamic>;
    }
    return null;
  }

  /// Builds a compact, human-readable reference block for one crop's full
  /// stage-by-stage micronutrient schedule, suitable for dropping directly
  /// into an LLM prompt as grounding context. Returns '' if the crop isn't
  /// in the dataset (caller should just proceed without this block — the
  /// model still has its own general knowledge to fall back on).
  static Future<String> buildPromptContext(String cropName) async {
    final entry = await lookup(cropName);
    if (entry == null) return '';

    final display  = entry['crop_display']?.toString() ?? cropName;
    final category = entry['category']?.toString() ?? '';
    final duration = entry['duration']?.toString() ?? '';
    final schedule = (entry['schedule'] as List?) ?? const [];
    if (schedule.isEmpty) return '';

    final buf = StringBuffer();
    buf.writeln('REFERENCE DATA — $display ($category, duration: $duration days), '
        'from CropO\'s agronomy micronutrient database:');
    for (final row in schedule) {
      final r = row as Map<String, dynamic>;
      final parts = <String>[
        '${r['stage'] ?? '?'} (${r['das'] ?? '?'})',
        '${r['nutrient'] ?? '?'}: ${r['dose'] ?? '?'} ${r['unit'] ?? ''}',
        'via ${r['source'] ?? '?'}',
        '${r['method'] ?? '?'}',
        if (r['apps'] != null) '${r['apps']} application(s)',
        if (r['interval'] != null) 'every ${r['interval']}',
        if (r['foliar_pct'] != null) '${r['foliar_pct']}% conc. in ${r['spray_water_l'] ?? '?'} L water/acre',
        if (r['timing'] != null) '${r['timing']}',
        '[${r['type'] ?? '?'}]',
      ];
      buf.writeln('- ${parts.join(' · ')}');
      if (r['deficiency_signs'] != null) {
        buf.writeln('  Deficiency signs: ${r['deficiency_signs']}');
      }
      if (r['soil_note'] != null) {
        buf.writeln('  Soil note: ${r['soil_note']}');
      }
      if (r['organic_alt'] != null) {
        buf.writeln('  Organic alternative: ${r['organic_alt']}');
      }
    }
    return buf.toString();
  }

  /// Whether the dataset has an entry for this crop at all — lets callers
  /// decide up front whether to mention "based on our agronomy database"
  /// vs relying purely on the model's general knowledge.
  static Future<bool> hasCrop(String cropName) async => (await lookup(cropName)) != null;
}
