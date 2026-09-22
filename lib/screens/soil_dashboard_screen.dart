import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import '../constants/app_constants.dart' show SoilData;
import '../config/app_env.dart';
import '../models/soil_models.dart';
import '../services/soil_param_api.dart';
import '../services/analytics_service.dart';
import '../services/analytics_business_events.dart';
import '../services/weather_service.dart';
import '../services/fertilizer_advisor.dart';
import 'insights_screen.dart' show TimedLayerPreview;

import '../widgets/tx.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  SOIL DASHBOARD SCREEN
//
//  Rebuilt from the provided reference design, wired to real data instead
//  of the sample/hardcoded values in that reference:
//    - N/P/K + 3-month trend   → SoilParamApi.fetchNpk
//    - pH/CEC/OC + trend       → SoilParamApi.fetchAnalysis
//    - Weather (temp/condition)→ WeatherService.fetchByCoords (real, not
//                                 the hardcoded "24°C SUNNY" in the reference)
//    - Plot name/crop/stage/area → the real field, not "Plot № 45 - Corn"
//
//  Three things in the reference were fabricated/placeholder and were
//  deliberately NOT carried over as-is — see the notes at each spot below:
//    1. "Soil Type: Silt Loam Horizon A" — this app has no soil
//       classification field anywhere; dropped rather than invented.
//    2. "12/12 PROBES ONLINE" — this app has no physical IoT soil probes
//       (satellite/API-derived data, not sensor hardware); replaced with
//       a real "Live · as of <actual API date>" freshness indicator.
//    3. The canned AI Agronomist text ("Apply 45kg/ha Urea...") — replaced
//       with a note generated from which of the REAL metrics is actually
//       furthest from its optimal band, kept general (no invented specific
//       dosages I can't verify for this crop/region).
//
//  optimalMin/optimalMax bands: N/P/K/CEC/OC use 40%-75% of this app's
//  EXISTING reference ceilings (already used elsewhere for the same 6
//  nutrients: N 500, P 200, K 400, CEC 60, OC 20 mg/kg or %) — a
//  consistent, disclosed derivation rather than invented crop-specific
//  agronomy numbers. pH uses 6.0-7.5, the standard general-purpose target
//  for most crops (mildly acidic to neutral), not proportional to the
//  0-14 pH scale (pH doesn't work as "higher is better").
// ═══════════════════════════════════════════════════════════════════════════

class SoilDashboardScreen extends StatefulWidget {
  final SoilData soilData;
  final VoidCallback onClose;
  final List<List<double>> polygon;
  final List<double> center;
  final String plotName;
  final String? plantationDate;
  final String initialSection; // kept for call-site compatibility, unused

  const SoilDashboardScreen({
    super.key,
    required this.soilData,
    required this.onClose,
    this.plotName = '',
    this.polygon = const [],
    this.center = const [20.5937, 78.9629],
    this.plantationDate,
    this.initialSection = 'npk',
    this.fieldDisplayName = '',
    this.cropType = '',
    this.cropVariety,
    this.cropStage = '',
    this.areaText = '',
  });

  final String fieldDisplayName;
  final String cropType;
  final String? cropVariety;
  final String cropStage;
  final String areaText;

  @override
  State<SoilDashboardScreen> createState() => _SoilDashboardScreenState();
}

class _SoilDashboardScreenState extends State<SoilDashboardScreen> {
  SoilNpkResult? _npk;
  SoilAnalysisResult? _analysis;
  WeatherData? _weather;
  bool _loading = true;

  // ── Visual Soil Health Check (photo → Gemini vision) ────────────────
  Uint8List? _soilPhotoBytes;
  Map<String, dynamic>? _soilPhotoResult;
  bool _soilPhotoAnalyzing = false;
  String? _soilPhotoError;

  @override
  void initState() {
    super.initState();
    AnalyticsService.logScreenView(screenName: 'soil_dashboard');
    AnalyticsService.logFeatureOpen(featureName: 'soil_analysis');
    _fetchAll();
  }

  Future<void> _fetchAll() async {
    setState(() => _loading = true);
    final today = DateTime.now().toString().split(' ')[0];
    final pDate = widget.plantationDate?.trim();
    final plantationForApi = (pDate != null && pDate.isNotEmpty) ? pDate : null;

    if (widget.plotName.isNotEmpty) {
      try {
        final r = await SoilParamApi.fetchNpk(
            plotName: widget.plotName, plantationDate: plantationForApi, endDate: today);
        if (mounted) setState(() => _npk = r);
      } catch (_) {}
      try {
        final r = await SoilParamApi.fetchAnalysis(
            plotName: widget.plotName, plantationDate: plantationForApi, date: today);
        if (mounted) setState(() => _analysis = r);
      } catch (_) {}
    }
    if (widget.center.length >= 2) {
      try {
        final w = await WeatherService.fetchByCoords(widget.center[0], widget.center[1]);
        if (mounted) setState(() => _weather = w);
      } catch (_) {}
    }
    if (mounted) setState(() => _loading = false);
  }

  MetricStatus _statusFor(double value, double min, double max) {
    if (value < min * 0.5) return MetricStatus.criticalLow;
    if (value < min) return MetricStatus.low;
    if (value <= max) return MetricStatus.optimal;
    if (value <= max * 1.3) return MetricStatus.high;
    return MetricStatus.excessive;
  }

  SoilMetric _buildMetric({
    required String id, required String name, required String code,
    required String symbol, required double value, required String unit,
    required double optimalMin, required double optimalMax,
    required String description, required List<double> history,
    required List<String> historyDates,
  }) {
    final status = _statusFor(value, optimalMin, optimalMax);
    double changeVsPrevious = 0;
    String trend = 'steady';
    if (history.length >= 2) {
      final prev = history[history.length - 2];
      changeVsPrevious = value - prev;
      if (changeVsPrevious.abs() > 0.01) trend = changeVsPrevious > 0 ? 'up' : 'down';
    }
    String? action;
    if (status == MetricStatus.criticalLow || status == MetricStatus.low) {
      action = 'Below target — plan a $name top-up.';
    } else if (status == MetricStatus.excessive) {
      action = '$name is well above target — avoid further application for now.';
    }
    return SoilMetric(
      id: id, name: name, code: code, symbol: symbol, value: value, unit: unit,
      optimalMin: optimalMin, optimalMax: optimalMax, status: status, trend: trend,
      changeVsPrevious: changeVsPrevious, description: description,
      actionRequired: action, history: history, historyDates: historyDates,
    );
  }

  SoilPlot get _plot {
    final npk = _npk;
    final an = _analysis;
    final metrics = <String, SoilMetric>{
      'nitrogen': _buildMetric(
          id: 'n', name: 'Nitrogen', code: 'N', symbol: 'N',
          value: npk?.soilN ?? widget.soilData.nitrogen, unit: 'mg/kg',
          optimalMin: 200, optimalMax: 375,
          description: 'Primary vegetative growth driver.',
          history: npk?.nitrogenTrend ?? const [], historyDates: npk?.trendDates ?? const []),
      'phosphorus': _buildMetric(
          id: 'p', name: 'Phosphorus', code: 'P', symbol: 'P',
          value: npk?.soilP ?? widget.soilData.phosphorus, unit: 'mg/kg',
          optimalMin: 80, optimalMax: 150,
          description: 'Root development & energy transfer.',
          history: npk?.phosphorusTrend ?? const [], historyDates: npk?.trendDates ?? const []),
      'potassium': _buildMetric(
          id: 'k', name: 'Potassium', code: 'K', symbol: 'K',
          value: npk?.soilK ?? widget.soilData.potassium, unit: 'mg/kg',
          optimalMin: 160, optimalMax: 300,
          description: 'Water regulation & disease resistance.',
          history: npk?.potassiumTrend ?? const [], historyDates: npk?.trendDates ?? const []),
      'cec': _buildMetric(
          id: 'cec', name: 'CEC', code: 'CEC', symbol: 'C',
          value: an?.cec ?? widget.soilData.cec, unit: 'cmol/kg',
          optimalMin: 24, optimalMax: 45,
          description: 'Soil\'s capacity to hold & supply nutrients.',
          history: an?.cecTrend ?? const [], historyDates: an?.trendDates ?? const []),
      'ph': _buildMetric(
          id: 'ph', name: 'Soil pH', code: 'pH', symbol: 'pH',
          value: an?.ph ?? widget.soilData.ph, unit: '',
          optimalMin: 6.0, optimalMax: 7.5,
          description: 'Nutrient availability index.',
          history: an?.phTrend ?? const [], historyDates: an?.trendDates ?? const []),
      'oc': _buildMetric(
          id: 'oc', name: 'Organic Carbon', code: 'OC', symbol: 'OC',
          value: an?.oc ?? widget.soilData.oc, unit: '%',
          optimalMin: 8, optimalMax: 15,
          description: 'Soil structure, water retention & microbial life.',
          history: an?.ocTrend ?? const [], historyDates: an?.trendDates ?? const []),
    };
    final avgScore = metrics.values.map((m) => m.score).reduce((a, b) => a + b) / metrics.length;
    final healthScore = (avgScore * 100).round();
    return SoilPlot(
      id: widget.plotName,
      name: widget.fieldDisplayName.isNotEmpty ? widget.fieldDisplayName : widget.plotName,
      number: int.tryParse(RegExp(r'\d+').firstMatch(widget.plotName)?.group(0) ?? '') ?? 0,
      cropType: [widget.cropType, widget.cropVariety].where((s) => (s ?? '').isNotEmpty).join(' · '),
      cropStage: widget.cropStage,
      areaHa: widget.areaText,
      healthScore: healthScore,
      healthStatus: healthScore >= 80
          ? 'Excellent'
          : healthScore >= 60
              ? 'Good'
              : healthScore >= 40
                  ? 'Fair'
                  : 'Attention Required',
      metrics: metrics,
    );
  }

  /// The metric furthest outside its optimal band, real data only.
  SoilMetric? get _worstMetric {
    final list = _plot.metrics.values.toList();
    if (list.isEmpty) return null;
    list.sort((a, b) => a.score.compareTo(b.score));
    final worst = list.first;
    return worst.score < 0.85 ? worst : null;
  }

  @override
  Widget build(BuildContext context) {
    final plot = _plot;
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0.5,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Color(0xFF0F172A)),
          onPressed: widget.onClose,
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(width: 8, height: 8, decoration: const BoxDecoration(
                  color: Color(0xFF059669), shape: BoxShape.circle)),
              const SizedBox(width: 8),
              const TX('SOIL NUTRIENTS ANALYTICS', style: TextStyle(
                  color: Color(0xFF0F172A), fontWeight: FontWeight.w900,
                  fontSize: 17, letterSpacing: 0.4)),
            ]),
            if (plot.name.isNotEmpty || plot.cropType.isNotEmpty)
              TX(
                [plot.name, plot.cropType].where((s) => s.isNotEmpty).join(' · '),
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.auto_awesome_rounded, color: Color(0xFF047857)),
            tooltip: tr('Ask AI Agronomist'),
            onPressed: () => _showAgronomistSheet(context, plot),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF475569)),
            onPressed: _fetchAll,
          ),
        ],
      ),
      body: TimedLayerPreview(
        featureCode: 'nutrient_uptake',
        title: 'Soil Nutrients Analytics',
        contentReady: !_loading,
        child: RefreshIndicator(
        onRefresh: _fetchAll,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _statusStrip(),
            const SizedBox(height: 16),
            _overallHealthCard(plot),
            const SizedBox(height: 20),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              const TX('SOIL & NUTRIENT LEVELS', style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2,
                  color: Color(0xFF64748B))),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5), borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: const Color(0xFFA7F3D0))),
                child: Text('${plot.metrics.length}${tr(' METRICS')}', style: const TextStyle(
                    fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF065F46))),
              ),
            ]),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: MediaQuery.of(context).size.width > 600 ? 2 : 1,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 1.7,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              children: plot.metrics.values.map(_nutrientCard).toList(),
            ),
            const SizedBox(height: 20),
            _visualSoilHealthCard(),
            const SizedBox(height: 20),
            _fertilizerRecommendationsCard(plot),
          ]),
        ),
      ),
      ),
    );
  }

  Widget _statusStrip() {
    final w = _weather;
    final weatherText = w != null
        ? '${w.tempC.toStringAsFixed(0)}°C · ${w.description}'
        : (_loading ? 'Loading weather…' : 'Weather unavailable');
    final freshness = _npk?.date ?? _analysis?.date;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE2E8F0))),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Flexible(child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.wb_sunny_rounded, size: 16, color: Color(0xFFD97706)),
          const SizedBox(width: 6),
          Flexible(child: TX(weatherText, overflow: TextOverflow.ellipsis, style: const TextStyle(
              fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)))),
        ])),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: const BoxDecoration(
              color: Color(0xFF10B981), shape: BoxShape.circle)),
          const SizedBox(width: 6),
          TX(freshness != null ? 'LIVE · $freshness' : 'LIVE',
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF047857))),
        ]),
      ]),
    );
  }

  Widget _overallHealthCard(SoilPlot plot) {
    final color = plot.healthScore >= 80
        ? const Color(0xFF2E7D32)
        : plot.healthScore >= 60
            ? const Color(0xFF66BB6A)
            : plot.healthScore >= 40
                ? const Color(0xFFD97706)
                : const Color(0xFFDC2626);
    final worst = _worstMetric;
    final description = worst == null
        ? 'All tracked nutrients are within their optimal range.'
        : 'Real-time reading: ${worst.name} is ${worst.status == MetricStatus.excessive || worst.status == MetricStatus.high ? 'above' : 'below'} target (${worst.value.toStringAsFixed(1)}${worst.unit.isNotEmpty ? ' ${worst.unit}' : ''} vs ${worst.optimalMin.toStringAsFixed(0)}-${worst.optimalMax.toStringAsFixed(0)} target).';
    return Container(
      decoration: BoxDecoration(
        color: Colors.white, borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [BoxShadow(color: Color(0x08000000), blurRadius: 10, offset: Offset(0, 4))],
      ),
      child: Column(children: [
        Container(height: 4, decoration: BoxDecoration(color: color,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(12)))),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              SizedBox(width: 64, height: 64, child: Stack(alignment: Alignment.center, children: [
                CircularProgressIndicator(
                    value: plot.healthScore / 100, strokeWidth: 6,
                    backgroundColor: const Color(0xFFE2E8F0),
                    valueColor: AlwaysStoppedAnimation<Color>(color)),
                TX('${plot.healthScore}%', style: const TextStyle(
                    fontWeight: FontWeight.w900, fontSize: 16, color: Color(0xFF0F172A))),
              ])),
              const SizedBox(width: 16),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TX(plot.healthStatus.toUpperCase(), style: const TextStyle(
                    fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFF0F172A))),
                const SizedBox(height: 4),
                TX(description, style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569), height: 1.3)),
              ])),
            ]),
            if (plot.cropStage.isNotEmpty || plot.areaHa.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 10),
              Row(children: [
                if (plot.cropStage.isNotEmpty) ...[
                  const Icon(Icons.eco_outlined, size: 14, color: Color(0xFF64748B)),
                  const SizedBox(width: 4),
                  TX(plot.cropStage, style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
                ],
                if (plot.cropStage.isNotEmpty && plot.areaHa.isNotEmpty) const SizedBox(width: 14),
                if (plot.areaHa.isNotEmpty) ...[
                  const Icon(Icons.crop_square_rounded, size: 14, color: Color(0xFF64748B)),
                  const SizedBox(width: 4),
                  TX(plot.areaHa, style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
                ],
              ]),
            ],
          ]),
        ),
      ]),
    );
  }

  Color _statusColor(MetricStatus s) {
    switch (s) {
      case MetricStatus.optimal: return const Color(0xFF059669);
      case MetricStatus.low: return const Color(0xFFD97706);
      case MetricStatus.criticalLow: return const Color(0xFFBE123C);
      case MetricStatus.high: return const Color(0xFFD97706);
      case MetricStatus.excessive: return const Color(0xFFBE123C);
    }
  }

  Widget _nutrientCard(SoilMetric metric) {
    final color = _statusColor(metric.status);
    final badgeBg = color.withOpacity(0.12);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Row(children: [
            Container(width: 32, height: 32, decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(8)),
                alignment: Alignment.center,
                child: TX(metric.symbol, style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF047857)))),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                TX(metric.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: () => showModalBottomSheet(
                    context: context,
                    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
                    builder: (_) => Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          const Icon(Icons.satellite_alt_rounded, color: Color(0xFF047857), size: 20),
                          const SizedBox(width: 8),
                          TX('How ${metric.name} is estimated', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                        ]),
                        const SizedBox(height: 10),
                        const TX(
                          'This value comes from satellite soil analysis, not a lab test — it\'s a '
                          'reliable estimate for tracking trends and planning fertilizer, calibrated '
                          'against real field data. For an exact number before a critical decision, a '
                          'physical soil test is still the most precise option.',
                          style: TextStyle(fontSize: 13, color: Color(0xFF475569), height: 1.45),
                        ),
                      ]),
                    ),
                  ),
                  child: const Icon(Icons.info_outline_rounded, size: 13, color: Color(0xFF94A3B8)),
                ),
              ]),
              TX('Satellite estimate', style: const TextStyle(fontSize: 9, color: Color(0xFF94A3B8), fontWeight: FontWeight.w600)),
              Text('${tr('Target: ')}${metric.optimalMin.toStringAsFixed(metric.unit == '' ? 1 : 0)}-${metric.optimalMax.toStringAsFixed(metric.unit == '' ? 1 : 0)} ${metric.unit}',
                  style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
            ]),
          ]),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(4)),
            child: TX(metric.status.name.toUpperCase(),
                style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: color)),
          ),
        ]),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic, children: [
          RichText(text: TextSpan(children: [
            TextSpan(text: metric.value.toStringAsFixed(1), style: const TextStyle(
                fontSize: 22, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
            TextSpan(text: ' ${metric.unit}', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
          ])),
          if (metric.history.length >= 2)
            Text('${metric.changeVsPrevious >= 0 ? '+' : ''}${metric.changeVsPrevious.toStringAsFixed(1)}${tr(' vs last reading')}',
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: color)),
        ]),
        if (metric.history.length >= 2)
          SizedBox(height: 32, child: LineChart(LineChartData(
            gridData: const FlGridData(show: false),
            titlesData: const FlTitlesData(show: false),
            borderData: FlBorderData(show: false),
            lineTouchData: const LineTouchData(enabled: false),
            lineBarsData: [LineChartBarData(
              spots: metric.history.asMap().entries.map((e) => FlSpot(e.key.toDouble(), e.value)).toList(),
              isCurved: true, color: color, barWidth: 2, dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(show: true, color: color.withOpacity(0.08)),
            )],
          )))
        else
          const SizedBox(height: 32, child: Center(child: TX('No trend history yet',
              style: TextStyle(fontSize: 10.5, color: Colors.black26)))),
      ]),
    );
  }

  // ── Visual Soil Health Check — photo in, Gemini-analyzed visual read
  // out. Deliberately framed as a visual/qualitative estimate, never as
  // lab-grade chemistry — a photo cannot show nitrogen or pH, and the
  // prompt below explicitly tells Gemini not to claim it can.
  static const _soilPhotoPrompt =
      "You are CropO's visual soil assessment assistant. Analyze this photo of soil and give a "
      "VISUAL, qualitative assessment only. You CANNOT determine exact nutrient content (N/P/K), "
      "pH, or lab-grade chemistry from a photo — do not claim to, and do not invent numbers for "
      "any of those. Base your assessment ONLY on what is visually observable: color, texture/"
      "grain size, visible organic matter, structure, cracking, crusting, or moisture signs.\n\n"
      "Respond with ONLY valid JSON, no markdown, this exact structure:\n"
      "{\"visual_health_score\":<0-100 integer, based on visual indicators only>,"
      "\"color_assessment\":\"<soil color and what it visually suggests>\","
      "\"texture_class\":\"Sandy|Loamy|Clay|Silty|Mixed|Unclear\","
      "\"organic_matter_estimate\":\"Low|Moderate|High|Unclear\","
      "\"structure_notes\":\"<crumbly/compacted/cracked/crusted etc>\","
      "\"drainage_signs\":\"<visible waterlogging, dryness cracking, or none evident>\","
      "\"summary\":\"<2-3 plain-language sentences>\","
      "\"recommendation\":\"<1 actionable suggestion based on visible signs>\"}\n\n"
      "If the photo does not clearly show bare soil, respond with exactly: "
      "{\"error\":\"No soil clearly visible in this photo. Please take a closer, well-lit photo of bare soil.\"}";

  Future<void> _pickSoilPhoto(ImageSource source) async {
    try {
      final file = await ImagePicker().pickImage(source: source, imageQuality: 85, maxWidth: 1280);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final ext = file.name.split('.').last.toLowerCase();
      final mime = ext == 'png' ? 'image/png' : 'image/jpeg';
      setState(() {
        _soilPhotoBytes = bytes;
        _soilPhotoResult = null;
        _soilPhotoError = null;
        _soilPhotoAnalyzing = true;
      });
      await _analyzeSoilPhoto(bytes, mime);
    } catch (e) {
      setState(() { _soilPhotoError = 'Could not open image. Please try again.'; _soilPhotoAnalyzing = false; });
    }
  }

  Future<void> _analyzeSoilPhoto(Uint8List bytes, String mime) async {
    if (AppEnv.geminiApiKey.isEmpty) {
      setState(() {
        _soilPhotoError = 'Add GEMINI_API_KEY in assets/app.env for visual soil analysis.';
        _soilPhotoAnalyzing = false;
      });
      return;
    }
    try {
      final body = jsonEncode({
        "contents": [{"parts": [
          {"text": _soilPhotoPrompt},
          {"inline_data": {"mime_type": mime, "data": base64Encode(bytes)}}
        ]}],
        "generationConfig": {
          "temperature": 0.1,
          "maxOutputTokens": 2048,
          "responseMimeType": "application/json",
        }
      });
      final res = await http.post(
        Uri.parse(AppEnv.geminiGenerateContentUrl()),
        headers: {'Content-Type': 'application/json'},
        body: body,
      ).timeout(const Duration(seconds: 60));

      if (!mounted) return;
      if (res.statusCode == 200) {
        final raw = jsonDecode(res.body);
        final text = (raw['candidates']?[0]?['content']?['parts']?[0]?['text'] as String? ?? '');
        Map<String, dynamic>? parsed;
        try { parsed = jsonDecode(text) as Map<String, dynamic>; } catch (_) {}
        if (parsed == null) {
          setState(() { _soilPhotoError = 'Could not read the analysis. Please try again.'; _soilPhotoAnalyzing = false; });
        } else if (parsed['error'] != null) {
          setState(() { _soilPhotoError = parsed!['error'].toString(); _soilPhotoAnalyzing = false; });
        } else {
          setState(() { _soilPhotoResult = parsed; _soilPhotoAnalyzing = false; });
        }
      } else {
        setState(() { _soilPhotoError = 'Analysis unavailable right now. Please try again later.'; _soilPhotoAnalyzing = false; });
      }
    } catch (e) {
      setState(() { _soilPhotoError = 'Something went wrong. Please check your connection and try again.'; _soilPhotoAnalyzing = false; });
    }
  }

  Widget _visualSoilHealthCard() {
    final result = _soilPhotoResult;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE2E8F0))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.camera_alt_rounded, color: Color(0xFF047857), size: 18),
          const SizedBox(width: 8),
          const TX('VISUAL SOIL HEALTH CHECK', style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.0, color: Color(0xFF64748B))),
        ]),
        const SizedBox(height: 4),
        Text(tr('A photo can show colour, texture and structure — not exact nutrients or pH. '
            'Pair this with the satellite estimate above, not instead of it.'),
            style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8), height: 1.35)),
        const SizedBox(height: 12),

        if (_soilPhotoAnalyzing)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: Column(children: [
              CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF047857)),
              SizedBox(height: 10),
              TX('Analyzing your soil photo…', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
            ])),
          )
        else if (result != null)
          _soilPhotoResultView(result)
        else ...[
          if (_soilPhotoError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(8)),
                child: Text(_soilPhotoError!, style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C))),
              ),
            ),
          Row(children: [
            Expanded(child: OutlinedButton.icon(
              onPressed: () => _pickSoilPhoto(ImageSource.camera),
              icon: const Icon(Icons.camera_alt_outlined, size: 16),
              label: const TX('Take Photo', style: TextStyle(fontSize: 12.5)),
              style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF047857),
                  side: const BorderSide(color: Color(0xFF047857)), padding: const EdgeInsets.symmetric(vertical: 10)),
            )),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton.icon(
              onPressed: () => _pickSoilPhoto(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined, size: 16),
              label: const TX('Gallery', style: TextStyle(fontSize: 12.5)),
              style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF047857),
                  side: const BorderSide(color: Color(0xFF047857)), padding: const EdgeInsets.symmetric(vertical: 10)),
            )),
          ]),
        ],
      ]),
    );
  }

  Widget _soilPhotoResultView(Map<String, dynamic> r) {
    final score = (r['visual_health_score'] as num?)?.toInt() ?? 0;
    final scoreColor = score >= 70 ? const Color(0xFF16A34A) : score >= 40 ? const Color(0xFFF59E0B) : const Color(0xFFDC2626);
    Widget row(String label, String? value) {
      if (value == null || value.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TX(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8))),
          TX(value, style: const TextStyle(fontSize: 12.5, color: Color(0xFF0F172A), height: 1.3)),
        ]),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (_soilPhotoBytes != null)
        ClipRRect(borderRadius: BorderRadius.circular(10),
            child: Image.memory(_soilPhotoBytes!, height: 140, width: double.infinity, fit: BoxFit.cover)),
      const SizedBox(height: 12),
      Row(children: [
        Container(
          width: 56, height: 56,
          decoration: BoxDecoration(color: scoreColor.withOpacity(0.12), shape: BoxShape.circle,
              border: Border.all(color: scoreColor, width: 2)),
          alignment: Alignment.center,
          child: TX('$score', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: scoreColor)),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const TX('Visual Health Score', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
          const TX('Based on visible colour, texture & structure only', style: TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8))),
        ])),
      ]),
      const SizedBox(height: 14),
      row('COLOUR', r['color_assessment']?.toString()),
      row('TEXTURE', r['texture_class']?.toString()),
      row('ORGANIC MATTER', r['organic_matter_estimate']?.toString()),
      row('STRUCTURE', r['structure_notes']?.toString()),
      row('DRAINAGE SIGNS', r['drainage_signs']?.toString()),
      row('SUMMARY', r['summary']?.toString()),
      row('SUGGESTION', r['recommendation']?.toString()),
      const SizedBox(height: 4),
      TextButton(
        onPressed: () => setState(() { _soilPhotoResult = null; _soilPhotoBytes = null; _soilPhotoError = null; }),
        child: const TX('Scan another photo', style: TextStyle(fontSize: 12, color: Color(0xFF047857))),
      ),
    ]);
  }

  Widget _fertilizerRecommendationsCard(SoilPlot plot) {
    final areaHa = FertilizerAdvisor.parseAreaHectares(plot.areaHa.isNotEmpty ? plot.areaHa : '1 Ac');
    final recs = <FertilizerRecommendation>[];
    for (final entry in {
      'nitrogen': 'Nitrogen', 'phosphorus': 'Phosphorus', 'potassium': 'Potassium',
    }.entries) {
      final metric = plot.metrics[entry.key];
      if (metric == null) continue;
      final rec = FertilizerAdvisor.recommend(
        nutrient: entry.value,
        currentMgKg: metric.value,
        targetMinMgKg: metric.optimalMin,
        areaHectares: areaHa,
      );
      if (rec != null) recs.add(rec);
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white, borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.eco_rounded, size: 16, color: Color(0xFF2E7D32)),
          const SizedBox(width: 6),
          const TX('FERTILIZER RECOMMENDATIONS', style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.0,
              color: Color(0xFF2E7D32))),
        ]),
        const SizedBox(height: 4),
        const TX(
          'General guidance from your current soil readings — not a substitute '
          'for a Soil Health Card or your local agricultural officer\'s '
          'recommendation. Quantities and prices are approximate; verify '
          'before purchasing.',
          style: TextStyle(fontSize: 11, color: Colors.black45, height: 1.35),
        ),
        const SizedBox(height: 14),
        if (recs.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: TX('N, P, and K are all at or above target — no fertilizer '
                'top-up needed right now.',
                style: TextStyle(fontSize: 13, color: Color(0xFF2E7D32), fontWeight: FontWeight.w600)),
          )
        else
          ...recs.map((r) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(color: const Color(0xFFE8F5E9), shape: BoxShape.circle),
                child: Center(child: TX(r.product == 'Urea' ? '🔋' : r.product == 'DAP' ? '💎' : '⚡',
                    style: const TextStyle(fontSize: 16))),
              ),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  TX(r.product, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                  const TX('  for  ', style: TextStyle(fontSize: 12, color: Colors.black38)),
                  TX(r.nutrient, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ]),
                const SizedBox(height: 2),
                TX(r.quantityLabel, style: const TextStyle(fontSize: 12.5, color: Color(0xFF334155))),
                const SizedBox(height: 4),
                Row(children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF3CD),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: const Color(0xFFE6B800).withOpacity(0.5)),
                    ),
                    child: TX(r.costLabel, style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF8A6D00))),
                  ),
                  const SizedBox(width: 6),
                  Flexible(child: TX(r.perBagLabel, style: TextStyle(
                      fontSize: 11, color: Colors.black45))),
                ]),
              ])),
            ]),
          )),
        const SizedBox(height: 4),
        const Divider(height: 20),
        const TX('CURRENT REFERENCE PRICES', style: TextStyle(
            fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.8, color: Colors.black38)),
        const SizedBox(height: 8),
        Row(children: FertilizerAdvisor.referencePrices.map((p) => Expanded(
          child: Column(children: [
            TX(p.product, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
            const SizedBox(height: 2),
            TX('₹${p.pricePerBag.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF2E7D32))),
            TX('per ${p.bagSizeKg.toStringAsFixed(0)}kg bag', style: const TextStyle(fontSize: 9.5, color: Colors.black38)),
          ]),
        )).toList()),
      ]),
    );
  }

  void _showAgronomistSheet(BuildContext context, SoilPlot plot) {
    final worst = _worstMetric;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20, top: 16, left: 16, right: 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            const Row(children: [
              Icon(Icons.auto_awesome_rounded, color: Color(0xFF047857)),
              SizedBox(width: 8),
              TX('SOIL SUMMARY', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
            ]),
            IconButton(icon: const Icon(Icons.close_rounded, size: 20), onPressed: () => Navigator.pop(ctx)),
          ]),
          const Divider(),
          const SizedBox(height: 6),
          if (worst == null) ...[
            const TX('All tracked nutrients are within their optimal range right now — no action needed.',
                style: TextStyle(fontSize: 13.5, color: Color(0xFF334155), height: 1.4)),
          ] else ...[
            TX(
                worst.status == MetricStatus.excessive || worst.status == MetricStatus.high
                    ? '${worst.name} is above target'
                    : '${worst.name} needs attention',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF047857))),
            const SizedBox(height: 6),
            Text(
                tr('${worst.name} is currently ${worst.value.toStringAsFixed(1)}${worst.unit.isNotEmpty ? ' ${worst.unit}' : ''}, '
                'against a target range of ${worst.optimalMin.toStringAsFixed(0)}-${worst.optimalMax.toStringAsFixed(0)} ${worst.unit}. '
                '${worst.actionRequired ?? ''}'),
                style: const TextStyle(fontSize: 13.5, color: Color(0xFF334155), height: 1.4)),
          ],
          const SizedBox(height: 8),
          const TX('This is a rule-based read of your latest data, not a substitute for a soil-test-backed '
              'fertiliser plan — treat it as a pointer to what to look at next.',
              style: TextStyle(fontSize: 11, color: Colors.black38, height: 1.3)),
        ]),
      ),
    );
  }
}
