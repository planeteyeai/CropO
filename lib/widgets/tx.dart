import 'package:flutter/material.dart';

import '../services/translator.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  TX — auto-translating drop-in replacement for Text
//
//    Text('Add Plot')   →   TX('Add Plot')
//
//  Always write the English string here — Translator handles finding
//  (or fetching + caching) the right translation for whatever language
//  is currently selected. If the translation isn't cached yet, TX shows
//  the English text and quietly rebuilds itself the moment Gemini's
//  answer comes back, with no setState plumbing needed at the call site.
// ═══════════════════════════════════════════════════════════════════════════
class TX extends StatelessWidget {
  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final TextDirection? textDirection;
  final StrutStyle? strutStyle;
  final String? semanticsLabel;
  final TextWidthBasis? textWidthBasis;
  final TextScaler? textScaler;

  const TX(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.textDirection,
    this.strutStyle,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textScaler,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Translator.instance,
      builder: (_, __) => Text(
        Translator.instance.tr(data),
        style: style,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
        softWrap: softWrap,
        textDirection: textDirection,
        strutStyle: strutStyle,
        semanticsLabel: semanticsLabel,
        textWidthBasis: textWidthBasis,
        textScaler: textScaler,
      ),
    );
  }
}

/// Helper for translating raw Strings used where a widget can't go —
/// hintText, labelText, tooltip messages, prefixText/suffixText, etc.
///
///   hintText: tr('Enter your name')
///
/// These refresh whenever the enclosing screen rebuilds. A language
/// switch and any newly-arrived Gemini translation both trigger a
/// full-app rebuild (see main.dart), so these stay in sync — they just
/// don't get the same one-widget-only rebuild that TX gets.
String tr(String source) => Translator.instance.tr(source);
