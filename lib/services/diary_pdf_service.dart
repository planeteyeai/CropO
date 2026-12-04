import 'dart:typed_data';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'diary_service.dart';
import 'report_pdf_support.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  DIARY PDF REPORTS — turns the farmer's diary entries for a day, week, or
//  month into a clean, printable PDF and saves it onto the phone
//  (Downloads/CropO on Android when possible). Share sheet is optional /
//  web-only — the report must land in local storage, not share-only.
//
//  Labels are eagerly translated into the selected app language; Unicode
//  script fonts come from ReportPdfSupport so Indic text renders correctly.
// ═══════════════════════════════════════════════════════════════════════════

enum DiaryReportRange { day, week, month }

class DiaryExportResult {
  /// Absolute path (or browser filename on web) where the PDF was saved.
  final String path;
  /// Short folder label for snackbars, e.g. "Download/CropO".
  final String locationLabel;
  const DiaryExportResult({required this.path, required this.locationLabel});
}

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

  /// Builds a PDF report and saves it to phone local storage.
  /// On web, triggers a browser download via [Printing.sharePdf].
  /// On mobile, writes into Downloads/CropO (or app Documents/CropO as
  /// fallback) and does NOT open a share sheet unless [alsoShare] is true.
  static Future<DiaryExportResult> export(
    DiaryReportRange range,
    DateTime anchor, {
    bool alsoShare = false,
  }) async {
    final bounds = _bounds(range, anchor);
    final entries = await DiaryService.getEntriesInRange(bounds.start, bounds.end);
    final bytes = await _build(
      rangeTitle: bounds.title,
      start: bounds.start,
      end: bounds.end,
      entries: entries,
    );
    final filename = _filename(range, anchor);

    if (kIsWeb) {
      await Printing.sharePdf(bytes: bytes, filename: filename);
      return DiaryExportResult(path: filename, locationLabel: 'Downloads');
    }

    final saved = await _saveToPhoneStorage(bytes, filename);
    if (alsoShare) {
      try {
        await Printing.sharePdf(bytes: bytes, filename: filename);
      } catch (_) {}
    }
    return saved;
  }

  /// Prefer the public Downloads/CropO folder so the farmer can open the
  /// file from the phone's Files / Downloads app without digging through
  /// app-private storage.
  static Future<DiaryExportResult> _saveToPhoneStorage(
      Uint8List bytes, String filename) async {
    final candidates = <({Directory dir, String label})>[];

    if (!kIsWeb && Platform.isAndroid) {
      candidates.add((
        dir: Directory('/storage/emulated/0/Download/CropO'),
        label: 'Download/CropO',
      ));
      try {
        final ext = await getExternalStorageDirectory();
        if (ext != null) {
          final root = ext.path.split('/Android/').first;
          if (root.isNotEmpty) {
            candidates.add((
              dir: Directory('$root/Download/CropO'),
              label: 'Download/CropO',
            ));
          }
        }
      } catch (_) {}
    }

    try {
      final docs = await getApplicationDocumentsDirectory();
      candidates.add((
        dir: Directory('${docs.path}/CropO_Reports'),
        label: 'CropO_Reports',
      ));
    } catch (_) {}

    Object? lastError;
    for (final c in candidates) {
      try {
        if (!c.dir.existsSync()) c.dir.createSync(recursive: true);
        final file = File('${c.dir.path}/$filename');
        await file.writeAsBytes(bytes, flush: true);
        return DiaryExportResult(path: file.path, locationLabel: c.label);
      } catch (e) {
        lastError = e;
      }
    }
    throw Exception('Could not save farm report locally: $lastError');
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
    final theme = await ReportPdfSupport.themeForAppLanguage();

    // Excluded entirely — app-usage/administrative noise with no real
    // farm-data value.
    const excludedCategories = {
      DiaryCategory.streak,
      DiaryCategory.account,
      DiaryCategory.language,
      DiaryCategory.plot,
      DiaryCategory.layer,
      DiaryCategory.chat,
    };
    final filteredEntries =
        entries.where((e) => !excludedCategories.contains(e.category)).toList();

    final grouped = <DateTime, List<DiaryEntry>>{};
    for (final e in filteredEntries) {
      final key = DateTime(e.timestamp.year, e.timestamp.month, e.timestamp.day);
      grouped.putIfAbsent(key, () => []).add(e);
    }
    final days = grouped.keys.toList()..sort();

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

    const farmDiaryEn = 'CropO Farm Diary';
    const generatedEn = 'Generated';
    const blurbEn =
        'This report was generated from the CropO app - your personal farm diary, '
        'actions, recommendations & readings recorded on CropO';
    const footerEn = 'Generated from the CropO app';
    const pageEn = 'Page';
    const ofEn = 'of';
    const summaryEn = 'Summary';
    const categoryEn = 'Category';
    const entriesEn = 'Entries';
    const totalRecordedEn = 'Total Recorded';
    const dailyLogEn = 'Daily Log';
    const emptyEn = 'No diary entries recorded in this period.';
    const timeEn = 'Time';
    const actionEn = 'Action';
    const detailsEn = 'Details';
    const valueEn = 'Value';

    final toTranslate = <String>{
      farmDiaryEn,
      generatedEn,
      blurbEn,
      footerEn,
      pageEn,
      ofEn,
      summaryEn,
      categoryEn,
      entriesEn,
      totalRecordedEn,
      dailyLogEn,
      emptyEn,
      timeEn,
      actionEn,
      detailsEn,
      valueEn,
      rangeTitle,
      ..._months,
      ..._weekdays,
      for (final cat in totalCats) cat.label,
      for (final e in filteredEntries) ...[
        e.category.label,
        e.title,
        e.detail,
        if (e.unit != null && e.unit!.isNotEmpty) e.unit!,
        if (e.valueLabel.isNotEmpty) e.valueLabel,
      ],
    };

    final t = await ReportPdfSupport.translatorForExport(toTranslate);
    String s(String english) => t(english);
    String txt(String raw) => ReportPdfSupport.sanitize(t(raw));

    String fmtDateLocalized(DateTime d) =>
        '${s(_weekdays[d.weekday - 1])}, ${d.day} ${s(_months[d.month - 1])} ${d.year}';
    String fmtDateShortLocalized(DateTime d) =>
        '${d.day} ${s(_months[d.month - 1])} ${d.year}';

    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(32, 36, 32, 32),
      theme: theme,
      header: (ctx) {
        if (ctx.pageNumber != 1) {
          return pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 8),
            decoration: const pw.BoxDecoration(
              border: pw.Border(bottom: pw.BorderSide(color: _green, width: 1)),
            ),
            child: pw.Text('${s(farmDiaryEn)} - ${txt(rangeTitle)}',
                style: const pw.TextStyle(fontSize: 9, color: _textLight)),
          );
        }
        return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            // Text brand only — no CropO logo/symbol.
            pw.Text('CropO',
                style: pw.TextStyle(
                    fontSize: 20, fontWeight: pw.FontWeight.bold, color: _green)),
            pw.Text('${s(generatedEn)} ${fmtDateShortLocalized(DateTime.now())}',
                style: const pw.TextStyle(fontSize: 9, color: _textLight)),
          ]),
          pw.SizedBox(height: 4),
          pw.Text(txt(rangeTitle),
              style: pw.TextStyle(
                  fontSize: 15, fontWeight: pw.FontWeight.bold, color: _textDark)),
          pw.SizedBox(height: 2),
          pw.Text(s(blurbEn),
              style: const pw.TextStyle(fontSize: 10, color: _textLight)),
          pw.SizedBox(height: 12),
          pw.Divider(color: _greenLight, thickness: 2),
        ]);
      },
      footer: (ctx) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(s(footerEn),
              style: const pw.TextStyle(fontSize: 9, color: _textLight)),
          pw.Text(
              '${s(pageEn)} ${ctx.pageNumber} ${s(ofEn)} ${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 9, color: _textLight)),
        ],
      ),
      build: (ctx) => [
        if (totalCats.isNotEmpty) ...[
          pw.Text(s(summaryEn),
              style: pw.TextStyle(
                  fontSize: 12, fontWeight: pw.FontWeight.bold, color: _textDark)),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerDecoration: const pw.BoxDecoration(color: _greenLight),
            headerStyle: pw.TextStyle(
                fontSize: 9, fontWeight: pw.FontWeight.bold, color: _green),
            cellStyle: const pw.TextStyle(fontSize: 9.5),
            cellPadding:
                const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            headers: [s(categoryEn), s(entriesEn), s(totalRecordedEn)],
            data: [
              for (final cat in totalCats)
                [
                  s(cat.label),
                  '${totals[cat]!.count}',
                  totals[cat]!.value == 0
                      ? '-'
                      : '${_fmtNum(totals[cat]!.value)}'
                          '${totals[cat]!.unit.isEmpty ? '' : ' ${txt(totals[cat]!.unit)}'}',
                ],
            ],
          ),
          pw.SizedBox(height: 18),
        ],
        pw.Text(s(dailyLogEn),
            style: pw.TextStyle(
                fontSize: 12, fontWeight: pw.FontWeight.bold, color: _textDark)),
        pw.SizedBox(height: 6),
        if (days.isEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 12),
            child: pw.Text(s(emptyEn),
                style: pw.TextStyle(
                    fontSize: 10.5,
                    color: _textLight,
                    fontStyle: pw.FontStyle.italic)),
          ),
        for (final day in days) ...[
          pw.SizedBox(height: 10),
          pw.Text(fmtDateLocalized(day),
              style: pw.TextStyle(
                  fontSize: 11, fontWeight: pw.FontWeight.bold, color: _green)),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            headerDecoration:
                const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F5F4)),
            headerStyle: pw.TextStyle(
                fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: _textLight),
            cellStyle: const pw.TextStyle(fontSize: 9),
            cellPadding:
                const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            columnWidths: const {
              0: pw.FlexColumnWidth(1.1),
              1: pw.FlexColumnWidth(1.5),
              2: pw.FlexColumnWidth(2.2),
              3: pw.FlexColumnWidth(3.2),
              4: pw.FlexColumnWidth(1.6),
            },
            headers: [
              s(timeEn),
              s(categoryEn),
              s(actionEn),
              s(detailsEn),
              s(valueEn),
            ],
            data: [
              for (final e in grouped[day]!)
                [
                  e.formattedTime,
                  s(e.category.label),
                  txt(e.title),
                  txt(e.detail),
                  e.valueLabel.isEmpty ? '-' : txt(e.valueLabel),
                ],
            ],
          ),
        ],
      ],
    ));

    return doc.save();
  }

  static String _fmtNum(num v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
}

