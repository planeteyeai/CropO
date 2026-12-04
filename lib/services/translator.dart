import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../main.dart' show appLocale;

// ═══════════════════════════════════════════════════════════════════════════
//  TRANSLATOR — offline catalogs generated once via Gemini
//  (tools/extract_and_translate.py → assets/i18n/{lang}.json)
//
//  No runtime Gemini calls for UI text. Missing keys fall back to English.
// ═══════════════════════════════════════════════════════════════════════════
class Translator extends ChangeNotifier {
  Translator._();
  static final Translator instance = Translator._();

  /// App languages (offline catalogs in assets/i18n).
  static const Map<String, String> languageNames = {
    'en': 'English',
    'hi': 'हिंदी (Hindi)',
    'mr': 'मराठी (Marathi)',
    'ta': 'தமிழ் (Tamil)',
    'te': 'తెలుగు (Telugu)',
    'kn': 'ಕನ್ನಡ (Kannada)',
    'or': 'ଓଡ଼ିଆ (Odia)',
    'ml': 'മലയാളം (Malayalam)',
    'gu': 'ગુજરાતી (Gujarati)',
  };

  static const List<String> localeCodes = [
    'en', 'hi', 'mr', 'ta', 'te', 'kn', 'or', 'ml', 'gu',
  ];

  /// langCode -> { englishSource -> translated }
  final Map<String, Map<String, String>> _catalogs = {};
  bool _initialized = false;
  String? _loadingLang;

  String get languageCode => appLocale.value.languageCode;

  /// Call once at app startup, before runApp(), right after loadLocale().
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    appLocale.addListener(_onLocaleChanged);
    await _ensureCatalog('en');
    final lang = languageCode;
    if (lang != 'en') await _ensureCatalog(lang);
  }

  void _onLocaleChanged() {
    final lang = languageCode;
    if (lang != 'en' && !_catalogs.containsKey(lang)) {
      _ensureCatalog(lang).then((_) => notifyListeners());
    } else {
      notifyListeners();
    }
  }

  Future<void> _ensureCatalog(String lang) async {
    if (_catalogs.containsKey(lang) || _loadingLang == lang) return;
    _loadingLang = lang;
    try {
      final raw = await rootBundle.loadString('assets/i18n/$lang.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _catalogs[lang] = {
        for (final e in decoded.entries) e.key.toString(): e.value.toString(),
      };
    } catch (_) {
      // Missing catalog → English fallbacks via tr().
      _catalogs[lang] = {};
    } finally {
      _loadingLang = null;
    }
  }

  static String _scrubBrand(String source) => source
      .replaceAll('CropEye', 'CropO')
      .replaceAll('CROPEYE', 'CROPO')
      .replaceAll('cropeye', 'cropo');

  /// Synchronous lookup — safe to call from inside build().
  String tr(String source) {
    final trimmed = source.trim();
    if (trimmed.isEmpty) return source;

    final scrubbed = _scrubBrand(source);

    final lang = languageCode;
    if (lang == 'en') return scrubbed;

    if (!_hasLetter(trimmed)) return _convertDigits(scrubbed, lang);

    final cached = _catalogs[lang]?[scrubbed];
    if (cached != null && cached.isNotEmpty) {
      return _convertDigits(_scrubBrand(cached), lang);
    }
    // Kick off lazy load if catalog not ready yet.
    if (!_catalogs.containsKey(lang)) {
      _ensureCatalog(lang).then((_) => notifyListeners());
    }
    return _convertDigits(scrubbed, lang);
  }

  /// PDF exporters: resolve labels from offline catalogs (no Gemini).
  Future<Map<String, String>> translateAll(Iterable<String> sources) async {
    final lang = languageCode;
    if (lang != 'en') await _ensureCatalog(lang);
    final out = <String, String>{};
    for (final source in sources) {
      out[source] = tr(source);
    }
    return out;
  }

  static const Map<String, String> _nativeDigits = {
    'hi': '०१२३४५६७८९',
    'mr': '०१२३४५६७८९',
    'kn': '೦೧೨೩೪೫೬೭೮೯',
    'ta': '௦௧௨௩௪௫௬௭௮௯',
    'te': '౦౧౨౩౪౫౬౭౮౯',
    'or': '୦୧୨୩୪୫୬୭୮୯',
    'gu': '૦૧૨૩૪૫૬૭૮૯',
    'ml': '൦൧൨൩൪൫൬൭൮൯',
  };

  String _convertDigits(String s, String lang) {
    final digits = _nativeDigits[lang];
    if (digits == null || !s.contains(RegExp(r'[0-9]'))) return s;
    final buf = StringBuffer();
    for (final unit in s.codeUnits) {
      if (unit >= 0x30 && unit <= 0x39) {
        buf.write(digits[unit - 0x30]);
      } else {
        buf.writeCharCode(unit);
      }
    }
    return buf.toString();
  }

  static final RegExp _letterPattern = RegExp(r'[A-Za-z]');
  bool _hasLetter(String s) => _letterPattern.hasMatch(s);

  /// No-op kept for older call sites / debug actions.
  Future<void> clearCache({String? langCode}) async {
    if (langCode == null) {
      _catalogs.clear();
      await _ensureCatalog('en');
      if (languageCode != 'en') await _ensureCatalog(languageCode);
    } else {
      _catalogs.remove(langCode);
      await _ensureCatalog(langCode);
    }
    notifyListeners();
  }
}
