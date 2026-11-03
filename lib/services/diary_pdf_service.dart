import 'dart:typed_data';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'diary_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  DIARY PDF REPORTS — turns the farmer's diary entries for a day, week, or
//  month into a clean, printable PDF. Uses Printing.sharePdf so the same
//  call works as "Save to Files" / "Download" on every platform (Android,
//  iOS, and Flutter Web triggers a browser download).
//
//  NOTE: PDF text uses the built-in base font (Helvetica), which only
//  renders Latin/ASCII characters. If a farmer types diary notes in a
//  non-Latin script, those characters may not render in the exported PDF.
// ═══════════════════════════════════════════════════════════════════════════

enum DiaryReportRange { day, week, month }

class DiaryPdfService {
  static const _green = PdfColor.fromInt(0xFF2E7D32);
  static const _greenLight = PdfColor.fromInt(0xFFE8F5E9);
  static const _textDark = PdfColor.fromInt(0xFF292524);
  static const _textLight = PdfColor.fromInt(0xFF6B7280);

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July',
    'August', 'September', 'October', 'November', 'December',
  ];
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  /// The PDF's base font only renders plain ASCII. Farmer-entered text (or
  /// text copied from elsewhere in the app) can contain em/en dashes, smart
  /// quotes, arrows, or emoji that would otherwise render as empty boxes —
  /// this converts the common ones to a safe equivalent and drops the rest.
  static String _ascii(String input) {
    final replaced = input
        .replaceAll('\u2014', ' - ')  // em dash —
        .replaceAll('\u2013', '-')    // en dash –
        .replaceAll('\u2018', "'").replaceAll('\u2019', "'")
        .replaceAll('\u201C', '"').replaceAll('\u201D', '"')
        .replaceAll('\u2026', '...') // ellipsis
        .replaceAll('\u2192', '->').replaceAll('\u2190', '<-')
        .replaceAll('\u2022', '-'); // bullet
    final buffer = StringBuffer();
    for (final rune in replaced.runes) {
      if ((rune >= 0x20 && rune <= 0x7E) || rune == 0x0A || rune == 0x09) {
        buffer.writeCharCode(rune);
      }
      // else: drop silently (emoji and other symbols the base font can't render)
    }
    return buffer.toString().trim();
  }

  /// Builds and shares/downloads a PDF report for the given range, anchored
  /// on [anchor] (e.g. the day tapped in the calendar, or the day currently
  /// open in the day-diary screen).
  static Future<void> export(DiaryReportRange range, DateTime anchor) async {
    final bounds = _bounds(range, anchor);
    final entries = await DiaryService.getEntriesInRange(bounds.start, bounds.end);
    final bytes = await _build(
      rangeTitle: bounds.title,
      start: bounds.start,
      end: bounds.end,
      entries: entries,
    );
    final filename = _filename(range, anchor);

    // Always keep a real, findable local copy — Printing.sharePdf's own
    // share sheet CAN save to Files, but only if the farmer specifically
    // picks that option; choosing "Share via WhatsApp" or similar
    // instead means nothing gets persisted at all. This guarantees a
    // copy exists on-device regardless of what they do with the share
    // sheet afterward.
    try {
      final dir = await getApplicationDocumentsDirectory();
      final destDir = Directory('${dir.path}/cropo_reports');
      if (!destDir.existsSync()) destDir.createSync(recursive: true);
      await File('${destDir.path}/$filename').writeAsBytes(bytes);
    } catch (_) {
      // Non-fatal — the farmer still gets the share sheet below even if
      // this local save fails for some reason (e.g. storage full).
    }

    await Printing.sharePdf(bytes: bytes, filename: filename);
  }

  static String _fmtDate(DateTime d) =>
      '${_weekdays[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]} ${d.year}';

  static String _fmtDateShort(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}';

  static ({DateTime start, DateTime end, String title}) _bounds(
      DiaryReportRange range, DateTime anchor) {
    switch (range) {
      case DiaryReportRange.day:
        return (start: anchor, end: anchor, title: 'Daily Report - ${_fmtDate(anchor)}');
      case DiaryReportRange.week:
        final start = anchor.subtract(Duration(days: anchor.weekday - 1));
        final end = start.add(const Duration(days: 6));
        return (
          start: start,
          end: end,
          title: 'Weekly Report - ${_fmtDateShort(start)} to ${_fmtDateShort(end)}',
        );
      case DiaryReportRange.month:
        final start = DateTime(anchor.year, anchor.month, 1);
        final end = DateTime(anchor.year, anchor.month + 1, 0);
        return (
          start: start,
          end: end,
          title: 'Monthly Report - ${_months[anchor.month - 1]} ${anchor.year}',
        );
    }
  }

  static String _filename(DiaryReportRange range, DateTime anchor) {
    final tag = '${anchor.year}-${anchor.month.toString().padLeft(2, '0')}'
        '-${anchor.day.toString().padLeft(2, '0')}';
    switch (range) {
      case DiaryReportRange.day:   return 'farm-diary-day-$tag.pdf';
      case DiaryReportRange.week:  return 'farm-diary-week-$tag.pdf';
      case DiaryReportRange.month: return 'farm-diary-month-$tag.pdf';
    }
  }

  static Future<Uint8List> _build({
    required String rangeTitle,
    required DateTime start,
    required DateTime end,
    required List<DiaryEntry> entries,
  }) async {
    final doc = pw.Document();

    // Excluded entirely — app-usage/administrative noise with no real
    // farm-data value: engagement streaks, sign-in/out, language
    // switches, plot renames, and satellite-layer navigation are all
    // about how the farmer used the app, not what happened on the
    // farm. Chat logs excluded too — a conversation transcript isn't a
    // measurement or a farm event. Kept: NPK, soil moisture, water
    // balance/uptake, irrigation, weather, market price, crop stage,
    // scans, bookings, recommendations, and anything the farmer
    // manually added themselves.
    const excludedCategories = {
      DiaryCategory.streak,
      DiaryCategory.account,
      DiaryCategory.language,
      DiaryCategory.plot,
      DiaryCategory.layer,
      DiaryCategory.chat,
    };
    final filteredEntries = entries.where((e) => !excludedCategories.contains(e.category)).toList();

    // Group entries by calendar day, oldest day first.
    final grouped = <DateTime, List<DiaryEntry>>{};
    for (final e in filteredEntries) {
      final key = DateTime(e.timestamp.year, e.timestamp.month, e.timestamp.day);
      grouped.putIfAbsent(key, () => []).add(e);
    }
    final days = grouped.keys.toList()..sort();

    // Totals-by-category summary (count + summed numeric value where present).
    final totals = <DiaryCategory, ({int count, num value, String unit})>{};
    for (final e in filteredEntries) {
      final prev = totals[e.category];
      final addValue = e.value ?? 0;
      totals[e.category] = (
        count: (prev?.count ?? 0) + 1,
        value: (prev?.value ?? 0) + addValue,
        unit: prev?.unit ?? (e.unit ?? ''),
      );
    }
    final totalCats = totals.keys.toList()
      ..sort((a, b) => totals[b]!.count.compareTo(totals[a]!.count));

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(32, 36, 32, 32),
      header: (ctx) {
        if (ctx.pageNumber != 1) {
          return pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 8),
            decoration: const pw.BoxDecoration(
              border: pw.Border(bottom: pw.BorderSide(color: _green, width: 1)),
            ),
            child: pw.Text('CropO Farm Diary - ${_ascii(rangeTitle)}',
                style: const pw.TextStyle(fontSize: 9, color: _textLight)),
          );
        }
        return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            pw.Row(children: [
              pw.Text('CropO', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: _green)),
            ]),
            pw.Text('Generated ${_fmtDateShort(DateTime.now())}',
                style: const pw.TextStyle(fontSize: 9, color: _textLight)),
          ]),
          pw.SizedBox(height: 4),
          pw.Text(_ascii(rangeTitle),
              style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _textDark)),
          pw.SizedBox(height: 2),
          pw.Text('This report was generated from the CropO app - your personal farm diary, '
              'actions, recommendations & readings recorded on CropO',
              style: const pw.TextStyle(fontSize: 10, color: _textLight)),
          pw.SizedBox(height: 12),
          pw.Divider(color: _greenLight, thickness: 2),
        ]);
      },
      footer: (ctx) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text('Generated from the CropO app', style: const pw.TextStyle(fontSize: 9, color: _textLight)),
          pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 9, color: _textLight)),
        ],
      ),
      build: (ctx) => [
        // ── Summary ────────────────────────────────────────────────
        if (totalCats.isNotEmpty) ...[
          pw.Text('Summary', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: _textDark)),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerDecoration: const pw.BoxDecoration(color: _greenLight),
            headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: _green),
            cellStyle: const pw.TextStyle(fontSize: 9.5),
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            headers: const ['Category', 'Entries', 'Total Recorded'],
            data: [
              for (final cat in totalCats)
                [
                  _ascii(cat.label),
                  '${totals[cat]!.count}',
                  totals[cat]!.value == 0
                      ? '-'
                      : '${_fmtNum(totals[cat]!.value)}'
                          '${totals[cat]!.unit.isEmpty ? '' : ' ${_ascii(totals[cat]!.unit)}'}',
                ],
            ],
          ),
          pw.SizedBox(height: 18),
        ],

        // ── Day-by-day log ─────────────────────────────────────────
        pw.Text('Daily Log', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: _textDark)),
        pw.SizedBox(height: 6),
        if (days.isEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 12),
            child: pw.Text('No diary entries recorded in this period.',
                style: pw.TextStyle(fontSize: 10.5, color: _textLight, fontStyle: pw.FontStyle.italic)),
          ),
        for (final day in days) ...[
          pw.SizedBox(height: 10),
          pw.Text(_fmtDate(day),
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: _green)),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F5F4)),
            headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: _textLight),
            cellStyle: const pw.TextStyle(fontSize: 9),
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            columnWidths: const {
              0: pw.FlexColumnWidth(1.1),
              1: pw.FlexColumnWidth(1.5),
              2: pw.FlexColumnWidth(2.2),
              3: pw.FlexColumnWidth(3.2),
              4: pw.FlexColumnWidth(1.6),
            },
            headers: const ['Time', 'Category', 'Action', 'Details', 'Value'],
            data: [
              for (final e in grouped[day]!)
                [
                  e.formattedTime,
                  _ascii(e.category.label),
                  _ascii(e.title),
                  _ascii(e.detail),
                  e.valueLabel.isEmpty ? '-' : _ascii(e.valueLabel),
                ],
            ],
          ),
        ],
      ],
    ));

    return doc.save();
  }

  static String _fmtNum(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
}
