import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../main.dart' show appLocale;
import 'api_service.dart';
import 'translator.dart';

/// Shared helpers for farmer-facing PDF exports: Unicode fonts for the
/// selected app language, eager Gemini translation, and farmer display
/// name. Reports use the text brand "CropO" only (no logo/symbol).
class ReportPdfSupport {
  ReportPdfSupport._();

  /// Theme that can render the current [appLocale] script (Devanagari for
  /// Marathi/Hindi, Kannada, Tamil, …). Latin Noto Sans is always a
  /// fallback so mixed English crop names still draw.
  static Future<pw.ThemeData> themeForAppLanguage() async {
    final lang = appLocale.value.languageCode;
    final latin = await PdfGoogleFonts.notoSansRegular();
    final latinBold = await PdfGoogleFonts.notoSansBold();

    pw.Font? script;
    pw.Font? scriptBold;
    try {
      switch (lang) {
        case 'hi':
        case 'mr':
          script = await PdfGoogleFonts.notoSansDevanagariRegular();
          scriptBold = await PdfGoogleFonts.notoSansDevanagariBold();
        case 'kn':
          script = await PdfGoogleFonts.notoSansKannadaRegular();
          scriptBold = await PdfGoogleFonts.notoSansKannadaBold();
        case 'ta':
          script = await PdfGoogleFonts.notoSansTamilRegular();
          scriptBold = await PdfGoogleFonts.notoSansTamilBold();
        case 'te':
          script = await PdfGoogleFonts.notoSansTeluguRegular();
          scriptBold = await PdfGoogleFonts.notoSansTeluguBold();
        case 'gu':
          script = await PdfGoogleFonts.notoSansGujaratiRegular();
          scriptBold = await PdfGoogleFonts.notoSansGujaratiBold();
        case 'pa':
          script = await PdfGoogleFonts.notoSansGurmukhiRegular();
          scriptBold = await PdfGoogleFonts.notoSansGurmukhiBold();
        case 'bn':
        case 'as':
          script = await PdfGoogleFonts.notoSansBengaliRegular();
          scriptBold = await PdfGoogleFonts.notoSansBengaliBold();
        case 'ml':
          script = await PdfGoogleFonts.notoSansMalayalamRegular();
          scriptBold = await PdfGoogleFonts.notoSansMalayalamBold();
        case 'or':
          script = await PdfGoogleFonts.notoSansOriyaRegular();
          scriptBold = await PdfGoogleFonts.notoSansOriyaBold();
        default:
          break;
      }
    } catch (_) {
      // Offline / font CDN failure — Latin-only theme still builds a PDF.
      script = null;
      scriptBold = null;
    }

    final base = script ?? latin;
    final bold = scriptBold ?? latinBold;
    return pw.ThemeData.withFont(
      base: base,
      bold: bold,
      fontFallback: [
        if (script != null) latin,
        if (scriptBold != null) latinBold,
      ],
    );
  }

  /// Translate every English label into the farmer's app language before
  /// the PDF is assembled. Returns a lookup that always has an entry for
  /// each input (English fallback when translation fails).
  static Future<String Function(String)> translatorForExport(
    Iterable<String> englishLabels,
  ) async {
    final map = await Translator.instance.translateAll(englishLabels);
    return (String english) => sanitize(map[english] ?? english);
  }

  /// Keep Indic / other Unicode letters; only strip emoji and normalize
  /// punctuation that Helvetica-era PDFs used to choke on.
  static String sanitize(String input) {
    final replaced = input
        .replaceAll('\u2014', ' - ')
        .replaceAll('\u2013', '-')
        .replaceAll('\u2018', "'")
        .replaceAll('\u2019', "'")
        .replaceAll('\u201C', '"')
        .replaceAll('\u201D', '"')
        .replaceAll('\u2026', '...')
        .replaceAll('\u2192', '->')
        .replaceAll('\u2190', '<-')
        .replaceAll('\u2022', '-')
        .replaceAll('\u00b2', '2')
        .replaceAll('\u00b7', '-');
    final buffer = StringBuffer();
    for (final rune in replaced.runes) {
      if (rune == 0x0A || rune == 0x09) {
        buffer.writeCharCode(rune);
        continue;
      }
      if (rune < 0x20) continue;
      // Emoji / dingbats — drop; script fonts won't cover them anyway.
      if (rune >= 0x1F300 && rune <= 0x1FAFF) continue;
      if (rune >= 0x2600 && rune <= 0x27BF) continue;
      if (rune >= 0xFE00 && rune <= 0xFE0F) continue;
      buffer.writeCharCode(rune);
    }
    return buffer.toString().trim();
  }

  /// Prefer an explicit name from the UI; otherwise pull from the farmer
  /// profile API.
  static Future<String> resolveFarmerName({String? provided}) async {
    final trimmed = provided?.trim() ?? '';
    if (trimmed.isNotEmpty) return sanitize(trimmed);
    try {
      final profile = await ApiService.getFarmerProfile();
      if (profile != null) {
        final parts = [
          profile['first_name'],
          profile['last_name'],
        ]
            .map((e) => e?.toString().trim() ?? '')
            .where((s) => s.isNotEmpty)
            .toList();
        if (parts.isNotEmpty) return sanitize(parts.join(' '));
        for (final key in ['full_name', 'name', 'farmer_name', 'username']) {
          final v = profile[key]?.toString().trim() ?? '';
          if (v.isNotEmpty) return sanitize(v);
        }
      }
    } catch (_) {}
    return 'Farmer';
  }
}
