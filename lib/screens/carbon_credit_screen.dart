import 'package:flutter/material.dart';
import '../constants/app_constants.dart' show AppColors, FieldModel;
import '../services/carbon_credit_service.dart';
import '../services/diary_service.dart';
import '../services/fertilizer_advisor.dart';
import '../services/analytics_service.dart';
import '../services/analytics_business_events.dart';
import '../widgets/crop_field_overlay.dart' show classifyCropFamily, CropFamily;
import '../widgets/tx.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  CARBON CREDIT SCREEN
//
//  Rice-specific for now (matching the AWD methodology this is modelled
//  on) — cuts water use and methane emissions, estimates the resulting
//  tCO2e, and estimates the farmer's revenue share. Saved results feed
//  the reward card shown back in the Profile panel.
// ═══════════════════════════════════════════════════════════════════════════

class CarbonCreditScreen extends StatefulWidget {
  final FieldModel field;
  const CarbonCreditScreen({super.key, required this.field});

  @override
  State<CarbonCreditScreen> createState() => _CarbonCreditScreenState();
}

class _CarbonCreditScreenState extends State<CarbonCreditScreen> {
  bool _isRice = false;
  late final double _areaHectares;

  IrrigationPractice _practice = IrrigationPractice.singleAeration;
  late double _pricePerCredit;
  late double _farmerShare;

  CarbonCreditEstimate? _result;
  bool _loadingSaved = true;

  @override
  void initState() {
    super.initState();
    AnalyticsService.logScreenView(screenName: 'carbon_credit');
    AnalyticsService.logFeatureOpen(featureName: 'carbon_credits');
    _isRice = classifyCropFamily(widget.field.crop, widget.field.name) == CropFamily.rice;
    _areaHectares = FertilizerAdvisor.parseAreaHectares(
        widget.field.area.isNotEmpty ? widget.field.area : '1 Ac');
    _pricePerCredit = CarbonCreditService.defaultPricePerCreditInr;
    _farmerShare = CarbonCreditService.defaultFarmerSharePercent;
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final saved = await CarbonCreditService.loadResult(widget.field.id);
    if (!mounted) return;
    setState(() {
      _loadingSaved = false;
      if (saved != null) {
        _result = saved;
        _practice = saved.practice;
        _pricePerCredit = saved.pricePerCreditInr;
        _farmerShare = saved.farmerSharePercent;
      }
    });
  }

  Future<void> _calculate() async {
    final estimate = CarbonCreditService.calculate(
      practice: _practice,
      areaHectares: _areaHectares,
      pricePerCreditInr: _pricePerCredit,
      farmerSharePercent: _farmerShare,
    );
    setState(() => _result = estimate);
    await CarbonCreditService.saveResult(widget.field.id, estimate);
    DiaryService.log(
      category: DiaryCategory.carbonCredit,
      title: 'Carbon credit calculated',
      detail: '${estimate.tCO2eTotal.toStringAsFixed(2)} tCO2e - '
          '₹${estimate.farmerRevenueInr.toStringAsFixed(0)} estimated farmer revenue',
      value: estimate.farmerRevenueInr,
      unit: '₹',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        title: const TX('Carbon Credit Estimate'),
      ),
      body: _loadingSaved
          ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
          : !_isRice
              ? _buildNotRiceMessage()
              : _buildCalculator(),
    );
  }

  Widget _buildNotRiceMessage() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.eco_outlined, size: 44, color: AppColors.textLight),
          const SizedBox(height: 14),
          const TX('Carbon credit estimates are currently available for rice fields',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textDark)),
          const SizedBox(height: 8),
          TX(
            "This calculator is modelled on water-saving irrigation (AWD) for rice, since that's "
            "the practice with a well-established methane-reduction methodology. "
            + (widget.field.crop.isEmpty
                ? "This field doesn't have a crop set yet, so an estimate here wouldn't be meaningful."
                : "'${widget.field.crop}' isn't recognised as rice, so an estimate here wouldn't be meaningful yet."),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: AppColors.textLight, height: 1.4),
          ),
          const SizedBox(height: 20),
          TextButton(
            onPressed: () => setState(() => _isRice = true),
            child: const TX(
              'This is a rice field — let me calculate anyway',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primary),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _buildCalculator() {
    return ListView(padding: const EdgeInsets.all(16), children: [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.greenLight,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Row(children: [
          Icon(Icons.water_drop_outlined, color: AppColors.primary, size: 20),
          SizedBox(width: 10),
          Expanded(
            child: TX(
              'Cutting water use and methane emissions in rice fields can convert into '
              'carbon credits — a share of that revenue comes back to you.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textMedium, height: 1.4),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 18),

      _sectionLabel('IRRIGATION PRACTICE'),
      ...IrrigationPractice.values.map(_practiceTile),

      const SizedBox(height: 18),
      _sectionLabel('FIELD SIZE'),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.borderLight)),
        child: Row(children: [
          const Icon(Icons.crop_square_rounded, color: AppColors.textLight, size: 18),
          const SizedBox(width: 10),
          TX('${_areaHectares.toStringAsFixed(2)} hectares (from ${widget.field.area})',
              style: const TextStyle(fontSize: 13.5, color: AppColors.textDark, fontWeight: FontWeight.w600)),
        ]),
      ),

      const SizedBox(height: 18),
      _sectionLabel('ASSUMPTIONS (ADJUSTABLE)'),
      _numberRow(
        label: 'Price per credit (₹ / tCO₂e)',
        value: _pricePerCredit,
        onChanged: (v) => setState(() => _pricePerCredit = v),
        min: 100, max: 3000, divisions: 29,
      ),
      _numberRow(
        label: 'Your revenue share (%)',
        value: _farmerShare,
        onChanged: (v) => setState(() => _farmerShare = v),
        min: 30, max: 100, divisions: 70,
        isPercent: true,
      ),

      const SizedBox(height: 20),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: _calculate,
          icon: const Icon(Icons.calculate_outlined),
          label: const TX('Calculate estimate', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
      ),

      if (_result != null) ...[
        const SizedBox(height: 20),
        _buildResultCard(_result!),
      ],

      const SizedBox(height: 20),
      TX(
        'Estimate only — not a certified carbon credit calculation. Real issuance requires '
        'third-party verification (e.g. Verra, Gold Standard) under a registered project, and '
        'actual carbon prices vary by buyer and market conditions.',
        style: const TextStyle(fontSize: 11, color: AppColors.textLight, height: 1.4),
      ),
    ]);
  }

  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TX(text, style: const TextStyle(
        fontSize: 12, fontWeight: FontWeight.w900, color: AppColors.textLight, letterSpacing: 1.2)),
  );

  Widget _practiceTile(IrrigationPractice p) {
    final selected = _practice == p;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GestureDetector(
        onTap: () => setState(() => _practice = p),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected ? AppColors.primary.withOpacity(0.08) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? AppColors.primary : AppColors.borderLight,
                width: selected ? 1.5 : 1),
          ),
          child: Row(children: [
            Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off,
                color: selected ? AppColors.primary : AppColors.textLight, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TX(p.label, style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w800,
                    color: selected ? AppColors.primary : AppColors.textDark)),
                const SizedBox(height: 2),
                TX(p.description, style: const TextStyle(fontSize: 12, color: AppColors.textLight)),
                if (p != IrrigationPractice.continuousFlooding) ...[
                  const SizedBox(height: 4),
                  TX('~${p.reductionPercent.toStringAsFixed(0)}% less methane vs. continuous flooding',
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.primary)),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _numberRow({
    required String label,
    required double value,
    required ValueChanged<double> onChanged,
    required double min,
    required double max,
    required int divisions,
    bool isPercent = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: TX(label, style: const TextStyle(fontSize: 13, color: AppColors.textMedium))),
          TX(isPercent ? '${value.toStringAsFixed(0)}%' : '₹${value.toStringAsFixed(0)}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.textDark)),
        ]),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(activeTrackColor: AppColors.primary),
          child: Slider(value: value, min: min, max: max, divisions: divisions, onChanged: onChanged),
        ),
      ]),
    );
  }

  Widget _buildResultCard(CarbonCreditEstimate r) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [AppColors.primary, Color(0xFF1B5E20)],
            begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.emoji_events_outlined, color: Colors.white, size: 20),
          SizedBox(width: 8),
          TX('Estimated Reward', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14)),
        ]),
        const SizedBox(height: 12),
        TX('₹${r.farmerRevenueInr.toStringAsFixed(0)} / season',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 28)),
        const SizedBox(height: 4),
        TX('your ${r.farmerSharePercent.toStringAsFixed(0)}% share of ₹${r.grossValueInr.toStringAsFixed(0)} total credit value',
            style: TextStyle(color: Colors.white.withOpacity(0.85), fontSize: 12.5)),
        const Divider(color: Colors.white24, height: 24),
        _resultLine('Methane reduction', '~${r.reductionPercent.toStringAsFixed(0)}% vs. continuous flooding'),
        _resultLine('CH₄ avoided', '${r.kgCH4ReducedTotal.toStringAsFixed(0)} kg / season'),
        _resultLine('Carbon credits', '${r.tCO2eTotal.toStringAsFixed(2)} tCO₂e'),
      ]),
    );
  }

  Widget _resultLine(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(children: [
      Expanded(child: TX(label, style: TextStyle(color: Colors.white.withOpacity(0.8), fontSize: 12.5))),
      TX(value, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
    ]),
  );
}
