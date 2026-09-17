import 'dart:convert';
import 'package:http/http.dart' as http;

import '../config/app_env.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  GEMINI TRANSLATION SERVICE
//
//  Batch-translates English UI strings to a target language using Gemini.
//  Called only by Translator (translator.dart) — never call this directly
//  from a screen. One call can carry dozens of strings, so switching
//  language on a whole screen costs one round trip, not one per label.
//
//  Strings are sent as an index-keyed JSON object ({"0": "Add Plot", ...})
//  rather than keyed by the English text itself — this sidesteps any
//  issue with Gemini altering/escaping a key, and handles duplicate
//  source strings correctly.
// ═══════════════════════════════════════════════════════════════════════════
class GeminiTranslationService {
  GeminiTranslationService._();

  static const Map<String, String> languageNames = {
    'hi': 'Hindi',
    'mr': 'Marathi',
    'kn': 'Kannada',
    'ta': 'Tamil',
    'gu': 'Gujarati',
    'pa': 'Punjabi',
    'te': 'Telugu',
    'bn': 'Bengali',
    'ml': 'Malayalam',
    'or': 'Odia',
    'as': 'Assamese',
  };

  /// Translates [texts] to [targetLangCode]. Returns a map of
  /// englishSource -> translatedText for every string it managed to
  /// translate. Missing entries (on failure) simply aren't in the map —
  /// callers fall back to the English original, never crash.
  static Future<Map<String, String>> translateBatch({
    required List<String> texts,
    required String targetLangCode,
  }) async {
    if (texts.isEmpty) return {};

    final apiKey = AppEnv.geminiApiKey;
    if (apiKey.isEmpty) return {};

    final langName = languageNames[targetLangCode] ?? targetLangCode;

    final payload = <String, String>{
      for (var i = 0; i < texts.length; i++) '$i': texts[i],
    };

    final prompt =
        'Translate every value in this JSON object from English to '
        '$langName. These are UI strings (buttons, labels, headings, '
        'hints, messages) from a farming/agriculture mobile app called '
        'cropO. Keep each translation short and natural for a small '
        'mobile screen — match the tone of the English original rather '
        'than translating overly literally.\n'
        'Rules:\n'
        '- If the English value is ALL CAPS, keep the translation in the '
        'same emphatic register (native script does not need Latin caps).\n'
        '- Do NOT translate: numbers, units, placeholder tokens like '
        '{name}/%s/%d, or short acronyms (NPK, GPS, AI, KML, GNDVI, NDVI, '
        'AI CAM, IRI). Leave those exactly as written.\n'
        '- Preserve punctuation such as trailing "...", "→", ":" where it '
        'makes sense in the target language.\n'
        '- Respond with ONLY a valid JSON object using the exact same '
        'keys as the input, mapping each key to its translated string. '
        'No markdown, no code fences, no commentary — JSON only.\n\n'
        '${jsonEncode(payload)}';

    final url = AppEnv.geminiGenerateContentUrl(model: 'gemini-2.5-flash');

    http.Response r;
    try {
      r = await http
          .post(
            Uri.parse(url),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {'parts': [{'text': prompt}]},
              ],
              'generationConfig': {
                'temperature': 0.2,
                'maxOutputTokens': 8192,
              },
            }),
          )
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      return {};
    }

    if (r.statusCode != 200) return {};

    Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }

    final text =
        decoded['candidates']?[0]?['content']?['parts']?[0]?['text']
            as String?;
    if (text == null || text.trim().isEmpty) return {};

    // Gemini sometimes wraps JSON in ```json fences despite instructions.
    final cleaned = text
        .trim()
        .replaceAll(RegExp(r'^```(json)?', multiLine: true), '')
        .replaceAll('```', '')
        .trim();

    Map<String, dynamic> parsed;
    try {
      parsed = jsonDecode(cleaned) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }

    final result = <String, String>{};
    parsed.forEach((key, value) {
      final idx = int.tryParse(key);
      if (idx == null || idx < 0 || idx >= texts.length) return;
      final translated = value?.toString().trim() ?? '';
      if (translated.isNotEmpty) result[texts[idx]] = translated;
    });
    return result;
  }
}
