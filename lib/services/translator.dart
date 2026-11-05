import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart' show appLocale;
import 'translation_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  TRANSLATOR
//
//  Single global cache + traffic-controller for on-the-fly Gemini
//  translation of every visible string in the app.
//
//  How it works:
//   • Every call site uses TX('English text') or tr('English text').
//   • tr() looks the string up in the in-memory cache for the current
//     language. If found → returned instantly, no network call.
//   • If not found → the English text is returned immediately (so the UI
//     never blanks or shows a spinner), AND the string is queued for a
//     debounced batch translation. Once a screen's worth of strings has
//     been queued (or ~450ms pass with no new ones), one Gemini call
//     translates the whole batch at once.
//   • Results are written into the cache, persisted to SharedPreferences,
//     and notifyListeners() fires — TX widgets rebuild themselves, and
//     main.dart also rebuilds the whole tree (covers tr() calls used for
//     raw String properties like hintText, which aren't individually
//     listenable).
//   • The language itself doesn't change until the user changes it from
//     Settings (appLocale) — Translator only reacts to that, it never
//     changes language on its own. Once a string is translated for a
//     language, it stays cached across app restarts until you clear it
//     or the string itself changes.
//
//  Cache growth (LRU eviction):
//   Static UI text (button labels, headers) repeats every single day —
//   once translated, it's cached forever and essentially never costs
//   another API call. But content that's regenerated daily (Today's
//   Plan, AI recommendations, alert messages with a live day-count baked
//   in) is the opposite: each day's wording is new and, once that day
//   passes, is never looked up again. Left unmanaged, the cache would
//   grow by that amount forever. Rather than trying to tag content as
//   "static" vs "dynamic" up front, each language's cache is a
//   recency-ordered map: every lookup (hit) moves that entry to the
//   "most recently used" end, and once a language's cache exceeds
//   [_maxEntriesPerLanguage], the oldest (least-recently-touched)
//   entries are evicted first. Frequently-used static strings get
//   touched constantly and never age out; one-off daily content
//   naturally falls off the back after it stops being viewed.
// ═══════════════════════════════════════════════════════════════════════════
class Translator extends ChangeNotifier {
  Translator._();
  static final Translator instance = Translator._();

  // v2: invalidate caches that still contained old "CropEye" brand strings.
  static const _cacheKey = 'gemini_translation_cache_v2';
  static const _flushDelay = Duration(milliseconds: 450);
  static const _maxBatchSize = 60;
  static const _maxEntriesPerLanguage = 800;

  /// langCode -> { englishSource -> translated }, each inner map ordered
  /// least-recently-used -> most-recently-used (see class doc above).
  final Map<String, Map<String, String>> _cache = {};

  final Set<String> _pending = {};
  final Set<String> _inFlight = {};
  Timer? _flushTimer;
  bool _initialized = false;
  bool _saveScheduled = false;

  String get languageCode => appLocale.value.languageCode;

  /// Call once at app startup, before runApp(), right after loadLocale().
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    appLocale.addListener(_onLocaleChanged);
    try {
      final prefs = await SharedPreferences.getInstance();
      // Drop the old v1 cache so leftover CropEye branding cannot resurface.
      await prefs.remove('gemini_translation_cache_v1');
      final raw = prefs.getString(_cacheKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        decoded.forEach((lang, map) {
          if (map is Map) {
            final cleaned = <String, String>{};
            map.forEach((k, v) {
              final key = k.toString();
              final val = v.toString();
              if (key.contains('CropEye') ||
                  key.contains('cropeye') ||
                  val.contains('CropEye') ||
                  val.contains('cropeye')) {
                return;
              }
              cleaned[key] = val;
            });
            _cache[lang] = cleaned;
          }
        });
      }
    } catch (_) {
      // Corrupt/unreadable cache — start clean rather than crash startup.
    }
  }

  void _onLocaleChanged() {
    // New language: drop anything queued for the old one and let widgets
    // re-request under the new language code on their next build.
    _pending.clear();
    _flushTimer?.cancel();
    notifyListeners();
  }

  /// Synchronous lookup — safe to call from inside build().
  /// Returns the cached translation if we have one; otherwise returns
  /// [source] unchanged (English) and queues it for background
  /// translation. When the translation arrives, listeners are notified
  /// and the next build picks it up.
  ///
  /// Numerals (0-9) are converted to the target language's native digits
  /// on every return path below — this is a fixed, local character
  /// lookup, not a Gemini call, so it happens instantly even for values
  /// that never need translation at all (a lone count, a percentage).
  String tr(String source) {
    final trimmed = source.trim();
    if (trimmed.isEmpty) return source;

    // Never let translations rewrite the product name back to CropEye.
    final scrubbed = source
        .replaceAll('CropEye', 'CropO')
        .replaceAll('CROPEYE', 'CROPO')
        .replaceAll('cropeye', 'cropo');

    final lang = languageCode;
    if (lang == 'en') return scrubbed;

    // Nothing to TRANSLATE if there's no letter in it at all (pure
    // numbers, percentages, units, currency, counts like "9+") — but the
    // digits themselves still get converted to the native numeral set
    // below. Skips wasted Gemini calls on values with unbounded
    // cardinality that carry no language content anyway.
    if (!_hasLetter(trimmed)) return _convertDigits(scrubbed, lang);

    final langCache = _cache[lang];
    final cached = langCache?[scrubbed];
    if (cached != null) {
      final safe = cached
          .replaceAll('CropEye', 'CropO')
          .replaceAll('CROPEYE', 'CROPO')
          .replaceAll('cropeye', 'cropo');
      _touch(langCache!, scrubbed, safe);
      return _convertDigits(safe, lang);
    }

    if (!_pending.contains(scrubbed) && !_inFlight.contains(scrubbed)) {
      _pending.add(scrubbed);
      _scheduleFlush();
    }
    return _convertDigits(scrubbed, lang);
  }

  /// Native digit sets for each supported language. Not every language
  /// listed elsewhere in the app has (or commonly uses) its own numeral
  /// glyphs distinct from 0-9 — only languages present here get their
  /// digits converted; anything absent (e.g. 'en') passes through
  /// untouched.
  static const Map<String, String> _nativeDigits = {
    'hi': '०१२३४५६७८९', // Hindi (Devanagari)
    'mr': '०१२३४५६७८९', // Marathi (Devanagari)
    'kn': '೦೧೨೩೪೫೬೭೮೯', // Kannada
    'ta': '௦௧௨௩௪௫௬௭௮௯', // Tamil
    'te': '౦౧౨౩౪౫౬౭౮౯', // Telugu
    'or': '୦୧୨୩୪୫୬୭୮୯', // Odia
  };

  /// Replaces every ASCII digit 0-9 in [s] with the equivalent glyph from
  /// [lang]'s native numeral set, leaving everything else (letters,
  /// punctuation, decimal points, the digits inside a date string, etc.)
  /// exactly as-is. A no-op for languages with no entry above.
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

  /// Moves [key] to the most-recently-used end of [map] (Dart's default
  /// Map is insertion-ordered, so remove+reinsert is enough — no extra
  /// bookkeeping needed per entry).
  void _touch(Map<String, String> map, String key, String value) {
    map.remove(key);
    map[key] = value;
  }

  static final RegExp _letterPattern = RegExp(r'[A-Za-z]');
  bool _hasLetter(String s) => _letterPattern.hasMatch(s);

  void _scheduleFlush() {
    _flushTimer?.cancel();
    _flushTimer = Timer(_flushDelay, _flush);
  }

  Future<void> _flush() async {
    if (_pending.isEmpty) return;
    final lang = languageCode;
    if (lang == 'en') {
      _pending.clear();
      return;
    }

    final batch = _pending.take(_maxBatchSize).toList();
    for (final s in batch) {
      _pending.remove(s);
      _inFlight.add(s);
    }

    try {
      final translated = await GeminiTranslationService.translateBatch(
        texts: batch,
        targetLangCode: lang,
      );
      if (translated.isNotEmpty) {
        final langCache = _cache.putIfAbsent(lang, () => {});
        // Insert as most-recently-used (removing any stale copy first so
        // re-insertion actually moves it to the end, not just overwrites
        // it in place).
        translated.forEach((k, v) => _touch(langCache, k, v));
        _evictIfNeeded(langCache);
        _persist();
        notifyListeners();
      }
    } catch (_) {
      // Leave untranslated for now — tr() will simply re-queue these the
      // next time that widget builds.
    } finally {
      for (final s in batch) {
        _inFlight.remove(s);
      }
      if (_pending.isNotEmpty) _scheduleFlush();
    }
  }

  /// Evicts least-recently-used entries once a language's cache passes
  /// [_maxEntriesPerLanguage]. Map iteration order is insertion order in
  /// Dart, and _touch() re-inserts on every hit, so the FRONT of the map
  /// is always whatever has gone longest without being looked up —
  /// exactly what a fresh day's one-off content becomes once that day
  /// is over, while frequently-used static UI strings keep getting
  /// pushed back to the end and are never the ones removed.
  void _evictIfNeeded(Map<String, String> langCache) {
    final excess = langCache.length - _maxEntriesPerLanguage;
    if (excess <= 0) return;
    final staleKeys = langCache.keys.take(excess).toList();
    for (final k in staleKeys) {
      langCache.remove(k);
    }
  }

  void _persist() {
    if (_saveScheduled) return;
    _saveScheduled = true;
    Future.microtask(() async {
      _saveScheduled = false;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKey, jsonEncode(_cache));
      } catch (_) {
        // Non-fatal — cache just won't survive a restart this time.
      }
    });
  }

  /// Wipe cached translations — e.g. a "Refresh translations" debug
  /// action, or after you've edited English source copy and want fresh
  /// translations instead of stale cached ones.
  Future<void> clearCache({String? langCode}) async {
    if (langCode == null) {
      _cache.clear();
    } else {
      _cache.remove(langCode);
    }
    _persist();
    notifyListeners();
  }
}
