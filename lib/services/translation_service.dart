// Runtime Gemini translation is disabled.
// UI strings are pre-translated once via tools/extract_and_translate.py
// into assets/i18n/{lang}.json and loaded by Translator.
class GeminiTranslationService {
  GeminiTranslationService._();

  static const Map<String, String> languageNames = {
    'hi': 'Hindi',
    'mr': 'Marathi',
    'ta': 'Tamil',
    'te': 'Telugu',
    'kn': 'Kannada',
    'or': 'Odia',
    'ml': 'Malayalam',
    'gu': 'Gujarati',
  };

  static Future<Map<String, String>> translateBatch({
    required List<String> texts,
    required String targetLangCode,
  }) async =>
      {};
}
