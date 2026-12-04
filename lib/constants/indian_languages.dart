import 'package:shared_preferences/shared_preferences.dart';

/// English + 22 Eighth Schedule languages of India.
/// Shared by AskO chat (`POST /chat` `language`) and AI plant-health scan
/// (`multipart` `language`). Codes are lowercase ISO-style.
class IndianLanguage {
  final String code;
  final String name;
  final String native;
  final bool rtl;

  const IndianLanguage({
    required this.code,
    required this.name,
    required this.native,
    this.rtl = false,
  });

  /// Chip / menu label: native script with English name.
  String get displayLabel =>
      native == name ? name : '$native ($name)';
}

class IndianLanguages {
  IndianLanguages._();

  static const prefKey = 'preferred_response_language';

  static const List<IndianLanguage> all = [
    IndianLanguage(code: 'en', name: 'English', native: 'English'),
    IndianLanguage(code: 'as', name: 'Assamese', native: 'অসমীয়া'),
    IndianLanguage(code: 'bn', name: 'Bengali', native: 'বাংলা'),
    IndianLanguage(code: 'brx', name: 'Bodo', native: 'बड़ो'),
    IndianLanguage(code: 'doi', name: 'Dogri', native: 'डोगरी'),
    IndianLanguage(code: 'gu', name: 'Gujarati', native: 'ગુજરાતી'),
    IndianLanguage(code: 'hi', name: 'Hindi', native: 'हिंदी'),
    IndianLanguage(code: 'kn', name: 'Kannada', native: 'ಕನ್ನಡ'),
    IndianLanguage(code: 'ks', name: 'Kashmiri', native: 'کٲشُر', rtl: true),
    IndianLanguage(code: 'kok', name: 'Konkani', native: 'कोंकणी'),
    IndianLanguage(code: 'mai', name: 'Maithili', native: 'मैथिली'),
    IndianLanguage(code: 'ml', name: 'Malayalam', native: 'മലയാളം'),
    IndianLanguage(code: 'mni', name: 'Manipuri', native: 'মৈতৈলোন্'),
    IndianLanguage(code: 'mr', name: 'Marathi', native: 'मराठी'),
    IndianLanguage(code: 'ne', name: 'Nepali', native: 'नेपाली'),
    IndianLanguage(code: 'or', name: 'Odia', native: 'ଓଡ଼ିଆ'),
    IndianLanguage(code: 'pa', name: 'Punjabi', native: 'ਪੰਜਾਬੀ'),
    IndianLanguage(code: 'sa', name: 'Sanskrit', native: 'संस्कृतम्'),
    IndianLanguage(code: 'sat', name: 'Santali', native: 'ᱥᱟᱱᱛᱟᱲᱤ'),
    IndianLanguage(code: 'sd', name: 'Sindhi', native: 'سنڌي', rtl: true),
    IndianLanguage(code: 'ta', name: 'Tamil', native: 'தமிழ்'),
    IndianLanguage(code: 'te', name: 'Telugu', native: 'తెలుగు'),
    IndianLanguage(code: 'ur', name: 'Urdu', native: 'اردو', rtl: true),
  ];

  static final Map<String, IndianLanguage> _byCode = {
    for (final l in all) l.code: l,
  };

  static IndianLanguage? byCode(String? code) {
    if (code == null || code.isEmpty) return null;
    return _byCode[normalize(code)];
  }

  /// Value for recommendation / plant-health / chat `language` query fields.
  /// Prefer English names (`Hindi`) — codes (`hi`) also work on the APIs.
  static String apiParam([String? codeOrName]) {
    final lang = byCode(normalize(codeOrName));
    return lang?.name ?? 'English';
  }

  /// BCP-47 / TTS tag for a language (`hi` → `hi-IN`).
  static String bcp47([String? codeOrName]) => ttsLocale(codeOrName);

  /// Short chip label for AskO (native script truncated for space).
  static String chipLabel(IndianLanguage lang) {
    if (lang.code == 'en') return 'EN';
    final n = lang.native;
    if (n.length <= 3) return n;
    return n.substring(0, 2);
  }

  /// Normalize name or code → lowercase code; unknown → `en`.
  static String normalize(String? raw) {
    if (raw == null) return 'en';
    final s = raw.trim().toLowerCase();
    if (s.isEmpty) return 'en';
    // Strip region: en-in → en
    final base = s.split(RegExp(r'[-_]')).first;
    if (_byCode.containsKey(base)) return base;
    for (final l in all) {
      if (l.name.toLowerCase() == s || l.native.toLowerCase() == s) {
        return l.code;
      }
    }
    return 'en';
  }

  static bool isRtl(String? code) => byCode(normalize(code))?.rtl ?? false;

  /// BCP-47 tag for TTS / speech (`hi` → `hi-IN`).
  static String ttsLocale(String? code) {
    final c = normalize(code);
    return c == 'en' ? 'en-IN' : '$c-IN';
  }

  static Future<String> loadPreferred({String fallback = 'en'}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return normalize(prefs.getString(prefKey) ?? fallback);
    } catch (_) {
      return normalize(fallback);
    }
  }

  static Future<void> savePreferred(String code) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, normalize(code));
    } catch (_) {}
  }
}
