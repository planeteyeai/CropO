import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../constants/app_constants.dart';
import 'diary_pdf_service.dart' show DiaryExportResult;
import 'report_pdf_support.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  2D FARM STRUCTURE PDF — plot area (measure-tool formula) × row/plant
//  spacing → plant count + schematic crop grid. Downloadable from My Lands.
// ═══════════════════════════════════════════════════════════════════════════

class FarmStructurePdfService {
  static const _green = PdfColor.fromInt(0xFF2E7D32);
  static const _greenLight = PdfColor.fromInt(0xFFE8F5E9);
  static const _textDark = PdfColor.fromInt(0xFF292524);
  static const _textLight = PdfColor.fromInt(0xFF6B7280);
  static const _dot = PdfColor.fromInt(0xFF43A047);

  static Future<DiaryExportResult> export(FieldModel field) async {
    final plan = FarmStructurePlan.fromField(field);
    final bytes = await _build(field, plan);
    final rawName = field.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    final safeName =
        rawName.length > 40 ? rawName.substring(0, 40) : rawName;
    final filename =
        'CropO_FarmStructure_${safeName}_${DateTime.now().millisecondsSinceEpoch}.pdf';

    if (kIsWeb) {
      await Printing.sharePdf(bytes: bytes, filename: filename);
      return DiaryExportResult(path: filename, locationLabel: 'Downloads');
    }
    return _saveToPhoneStorage(bytes, filename);
  }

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
    throw Exception('Could not save farm structure PDF: $lastError');
  }

  static Future<Uint8List> _build(FieldModel field, FarmStructurePlan plan) async {
    final farmerName = await ReportPdfSupport.resolveFarmerName();
    final theme = await ReportPdfSupport.themeForAppLanguage();

    // Eager-translate every English label into the farmer's app language
    // before the PDF is built (no logo/symbol — text "CropO" only).
    const titleEn = 'CropO 2D Farm Structure Report';
    const plotAreaEn = 'Plot area (Measure method)';
    const areaAcresEn = 'Area (acres)';
    const rowSpacingEn = 'Row spacing';
    const plantSpacingEn = 'Plant spacing';
    const plantFootprintEn = 'Plant footprint';
    const estimatedRowsEn = 'Estimated rows';
    const plantsPerRowEn = 'Plants per row (avg)';
    const totalPlantsEn = 'Total plants (grid)';
    const densityEn = 'Density';
    const suggestedEn = '(suggested for crop)';
    const yourSettingEn = '(your setting)';
    const perPlantEn = 'm2 per plant';
    const plantsPerAcreEn = 'plants / acre';
    const m2UnitEn = 'm2';
    const acresUnitEn = 'acres';
    const haUnitEn = 'ha';
    const schematicTitleEn = '2D crop arrangement (schematic)';
    const schematicBodyEn =
        'Each dot is one plant position from row x plant spacing inside the plot footprint. '
        'This is a planning layout, not a GPS survey of every stem.';
    const notesEn = 'Notes';
    const noteAreaEn =
        'Area uses the same equirectangular shoelace method as Measure > Area.';
    const noteSuggestedEn =
        'Spacing shown includes CropO suggestions where you have not set custom values.';
    const noteCustomEn = 'Spacing uses the values saved for this plot.';
    const noteTotalEn =
        'Total plants = plants that fit a rectangular grid of the plot area at the chosen spacing.';
    const plotLabelEn = 'Plot';
    const farmerLabelEn = 'Farmer';
    const generatedEn = 'Generated';
    const previewCappedEn = '(preview capped)';
    const showingEn = 'Showing';
    const ofEn = 'of';
    const gridEn = 'grid';

    final t = await ReportPdfSupport.translatorForExport([
      titleEn,
      plotAreaEn,
      areaAcresEn,
      rowSpacingEn,
      plantSpacingEn,
      plantFootprintEn,
      estimatedRowsEn,
      plantsPerRowEn,
      totalPlantsEn,
      densityEn,
      suggestedEn,
      yourSettingEn,
      perPlantEn,
      plantsPerAcreEn,
      m2UnitEn,
      acresUnitEn,
      haUnitEn,
      schematicTitleEn,
      schematicBodyEn,
      notesEn,
      noteAreaEn,
      noteSuggestedEn,
      noteCustomEn,
      noteTotalEn,
      plotLabelEn,
      farmerLabelEn,
      generatedEn,
      previewCappedEn,
      showingEn,
      ofEn,
      gridEn,
      field.name,
      field.crop,
      if (field.cropVariety != null) field.cropVariety!,
      farmerName,
    ]);

    String s(String english) => t(english);
    String txt(String raw) => ReportPdfSupport.sanitize(t(raw));

    final areaValue = plan.area.sqm < 100
        ? '${plan.area.sqm.toStringAsFixed(1)} ${s(m2UnitEn)}'
        : '${plan.area.sqm.toStringAsFixed(0)} ${s(m2UnitEn)} - '
            '${plan.area.acres.toStringAsFixed(3)} ${s(acresUnitEn)} - '
            '${plan.area.hectares.toStringAsFixed(3)} ${s(haUnitEn)}';

    final drawRows = plan.rows.clamp(1, 24);
    final drawCols = plan.plantsPerRow.clamp(1, 36);
    final capped = plan.totalPlants > drawRows * drawCols;
    final previewLine =
        '${s(showingEn)} ${drawRows}x$drawCols ${s(ofEn)} ${plan.rows}x${plan.plantsPerRow} ${s(gridEn)}'
        '${capped ? ' ${s(previewCappedEn)}' : ''}';

    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        theme: theme,
        build: (ctx) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(16),
            decoration: pw.BoxDecoration(
              color: _greenLight,
              borderRadius: pw.BorderRadius.circular(12),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                // Text brand only — no CropO logo/symbol glyph.
                pw.Text(s(titleEn),
                    style: pw.TextStyle(
                        fontSize: 18,
                        fontWeight: pw.FontWeight.bold,
                        color: _green)),
                pw.SizedBox(height: 6),
                pw.Text('${s(plotLabelEn)}: ${txt(field.name)}',
                    style: pw.TextStyle(
                        fontSize: 14,
                        fontWeight: pw.FontWeight.bold,
                        color: _textDark)),
                pw.Text('${s(farmerLabelEn)}: ${txt(farmerName)}',
                    style: const pw.TextStyle(fontSize: 11, color: _textLight)),
                pw.SizedBox(height: 2),
                pw.Text(
                    txt(
                      '${field.crop}${field.cropVariety != null ? ' - ${field.cropVariety}' : ''}',
                    ),
                    style: const pw.TextStyle(fontSize: 11, color: _textLight)),
              ],
            ),
          ),
          pw.SizedBox(height: 16),
          _kv(s(plotAreaEn), ReportPdfSupport.sanitize(areaValue)),
          _kv(s(areaAcresEn), plan.area.acres.toStringAsFixed(3)),
          _kv(
              s(rowSpacingEn),
              '${plan.rowM.toStringAsFixed(2)} m  '
              '${plan.usedSuggestedRow ? s(suggestedEn) : s(yourSettingEn)}'),
          _kv(
              s(plantSpacingEn),
              '${plan.plantM.toStringAsFixed(2)} m  '
              '${plan.usedSuggestedPlant ? s(suggestedEn) : s(yourSettingEn)}'),
          _kv(
              s(plantFootprintEn),
              '${(plan.rowM * plan.plantM).toStringAsFixed(2)} ${s(perPlantEn)}'),
          _kv(s(estimatedRowsEn), '${plan.rows}'),
          _kv(s(plantsPerRowEn), '${plan.plantsPerRow}'),
          _kv(s(totalPlantsEn), '${plan.totalPlants}'),
          _kv(
              s(densityEn),
              '${plan.plantsPerAcre.toStringAsFixed(0)} ${s(plantsPerAcreEn)}'),
          pw.SizedBox(height: 18),
          pw.Text(s(schematicTitleEn),
              style: pw.TextStyle(
                  fontSize: 13,
                  fontWeight: pw.FontWeight.bold,
                  color: _textDark)),
          pw.SizedBox(height: 6),
          pw.Text(
            s(schematicBodyEn),
            style: const pw.TextStyle(fontSize: 9, color: _textLight),
          ),
          pw.SizedBox(height: 10),
          _layoutDiagram(plan, previewLine),
          pw.SizedBox(height: 16),
          pw.Text(s(notesEn),
              style: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                  color: _textDark)),
          pw.SizedBox(height: 4),
          pw.Bullet(text: s(noteAreaEn)),
          pw.Bullet(
              text: s(plan.usedSuggestedRow || plan.usedSuggestedPlant
                  ? noteSuggestedEn
                  : noteCustomEn)),
          pw.Bullet(text: s(noteTotalEn)),
          pw.SizedBox(height: 12),
          pw.Text(
            '${s(generatedEn)} ${DateTime.now().toIso8601String().split('.').first}',
            style: const pw.TextStyle(fontSize: 8, color: _textLight),
          ),
        ],
      ),
    );
    return doc.save();
  }

  static pw.Widget _kv(String k, String v) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 6),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(
              width: 160,
              child: pw.Text(k,
                  style: const pw.TextStyle(fontSize: 10, color: _textLight)),
            ),
            pw.Expanded(
              child: pw.Text(v,
                  style: pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                      color: _textDark)),
            ),
          ],
        ),
      );

  static pw.Widget _layoutDiagram(FarmStructurePlan plan, String previewLine) {
    final drawRows = plan.rows.clamp(1, 24);
    final drawCols = plan.plantsPerRow.clamp(1, 36);
    return pw.Container(
      height: 260,
      width: double.infinity,
      padding: const pw.EdgeInsets.all(12),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: _green, width: 1.5),
        borderRadius: pw.BorderRadius.circular(8),
        color: PdfColors.white,
      ),
      child: pw.Column(
        children: [
          pw.Expanded(
            child: pw.Center(
              child: pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
                children: [
                  for (var rIdx = 0; rIdx < drawRows; rIdx++)
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
                      children: [
                        for (var cIdx = 0; cIdx < drawCols; cIdx++)
                          pw.Container(
                            width: 5,
                            height: 5,
                            decoration: const pw.BoxDecoration(
                              color: _dot,
                              shape: pw.BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            previewLine,
            style: const pw.TextStyle(fontSize: 8, color: _textLight),
          ),
        ],
      ),
    );
  }
}

class FarmStructurePlan {
  final AreaMetrics area;
  final double rowM;
  final double plantM;
  final bool usedSuggestedRow;
  final bool usedSuggestedPlant;
  final int rows;
  final int plantsPerRow;
  final int totalPlants;

  const FarmStructurePlan({
    required this.area,
    required this.rowM,
    required this.plantM,
    required this.usedSuggestedRow,
    required this.usedSuggestedPlant,
    required this.rows,
    required this.plantsPerRow,
    required this.totalPlants,
  });

  double get plantsPerAcre =>
      area.acres > 0 ? totalPlants / area.acres : 0;

  factory FarmStructurePlan.fromField(FieldModel field) {
    final fromPoly = field.polygon.length >= 3
        ? PlotAreaCalculator.calculate(field.polygon)
        : null;
    final area = fromPoly ??
        PlotAreaCalculator.fromAreaM2(_parseAreaToSqm(field.area)) ??
        const AreaMetrics(sqm: 0, hectares: 0, acres: 0);

    final suggested = PlotAreaCalculator.suggestedSpacingM(field.crop);
    final usedSuggestedRow = field.rowSpacingM <= 0;
    final usedSuggestedPlant = field.plantSpacingM <= 0;
    final rowM = usedSuggestedRow ? suggested.$1 : field.rowSpacingM;
    final plantM = usedSuggestedPlant ? suggested.$2 : field.plantSpacingM;

    // Approximate plot as a rectangle of equal area for planning layout.
    // Prefer polygon aspect ratio when available.
    double widthM;
    double heightM;
    if (field.polygon.length >= 3) {
      final bounds = _boundsMeters(field.polygon);
      widthM = bounds.$1;
      heightM = bounds.$2;
      if (widthM <= 0 || heightM <= 0) {
        final side = math.sqrt(math.max(area.sqm, 1));
        widthM = side;
        heightM = side;
      }
    } else {
      final side = math.sqrt(math.max(area.sqm, 1));
      widthM = side;
      heightM = side;
    }

    final safeRow = rowM <= 0 ? 1.0 : rowM;
    final safePlant = plantM <= 0 ? 1.0 : plantM;
    final rows = math.max(1, (heightM / safeRow).floor());
    final plantsPerRow = math.max(1, (widthM / safePlant).floor());
    // Prefer area-based capacity so total matches acreage x spacing.
    final byArea = math.max(1, (area.sqm / (safeRow * safePlant)).floor());
    final byGrid = rows * plantsPerRow;
    final total = math.min(byArea, byGrid);

    return FarmStructurePlan(
      area: area,
      rowM: safeRow,
      plantM: safePlant,
      usedSuggestedRow: usedSuggestedRow,
      usedSuggestedPlant: usedSuggestedPlant,
      rows: rows,
      plantsPerRow: plantsPerRow,
      totalPlants: total > 0 ? total : byArea,
    );
  }

  static double _parseAreaToSqm(String label) {
    final m = RegExp(r'([\d.]+)').firstMatch(label);
    if (m == null) return 0;
    final n = double.tryParse(m.group(1)!) ?? 0;
    final lower = label.toLowerCase();
    if (lower.contains('ac')) return n * 4046.86;
    if (lower.contains('ha')) return n * 10000;
    if (lower.contains('m')) return n;
    return n * 4046.86;
  }

  static (double widthM, double heightM) _boundsMeters(List<List<double>> poly) {
    double minLat = poly.first[0], maxLat = poly.first[0];
    double minLng = poly.first[1], maxLng = poly.first[1];
    for (final p in poly) {
      minLat = math.min(minLat, p[0]);
      maxLat = math.max(maxLat, p[0]);
      minLng = math.min(minLng, p[1]);
      maxLng = math.max(maxLng, p[1]);
    }
    final midLat = ((minLat + maxLat) / 2) * math.pi / 180;
    final heightM = (maxLat - minLat) * 111319.5;
    final widthM = (maxLng - minLng) * math.cos(midLat) * 111319.5;
    return (widthM.abs(), heightM.abs());
  }
}
