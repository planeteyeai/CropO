import 'package:flutter/material.dart';
import '../constants/app_strings.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import '../constants/app_constants.dart';
import '../constants/crop_data.dart';
import '../services/api_service.dart';
import '../widgets/common_widgets.dart';
import '../widgets/crop_field_overlay.dart' show classifyCropFamily, CropFamily;
import 'map_plot_screen.dart';
import '../utils/mixpanel_events.dart';

import '../widgets/tx.dart';
class AddPlotScreen extends StatefulWidget {
  final void Function(Map<String, dynamic>?) onComplete;
  final VoidCallback onBack;
  // farmer_id from registration; null = not yet registered (fallback)
  final int? farmerId;

  const AddPlotScreen({
    super.key,
    required this.onComplete,
    required this.onBack,
    this.farmerId,
  });

  @override
  State<AddPlotScreen> createState() => _AddPlotScreenState();
}

class _AddPlotScreenState extends State<AddPlotScreen> {
  final _key = GlobalKey<FormState>();
  bool _showMap = false, _loading = false;
  String? _error;

  String _cropType = '', _cropVariety = '', _irrigation = irrigationTypes[0];
  DateTime _plantDate = DateTime.now();
  // Grapes-only — anchor dates the stage calendar needs. Optional: a
  // farmer adding a new vine may not have pruned yet, and these can
  // always be filled in later.
  DateTime? _foundationPruningDate;
  DateTime? _fruitPruningDate;
  bool get _isGrapes => classifyCropFamily(_cropType, _plotName.text) == CropFamily.grape;
  final _plotName = TextEditingController();
  // Soil type dropdown — values auto-fill sand/silt/clay
  String _soilType = 'Clay Loam'; // default
  static const Map<String, Map<String, int>> _soilPresets = {
    'Clay':       {'sand': 23, 'silt': 31, 'clay': 46},  // midpoint of range
    'Sandy Loam': {'sand': 47, 'silt': 22, 'clay': 31},
    'Clay Loam':  {'sand': 29, 'silt': 34, 'clay': 37},
    'Loam':       {'sand': 51, 'silt': 29, 'clay': 20},
  };
  // Crop spacing — farmer-entered, used for accurate animation
  double _rowSpacingM  = 0.0;  // metres between rows  (0 = use default)
  double _plantSpacingM = 0.0; // metres between plants (0 = use default)

  @override
  void dispose() {
    _plotName.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _plantDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
            colorScheme:
                const ColorScheme.light(primary: AppColors.primary)),
        child: child!,
      ),
    );
    if (d != null) setState(() => _plantDate = d);
  }

  Future<void> _pickFoundationPruningDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _foundationPruningDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
            colorScheme:
                const ColorScheme.light(primary: AppColors.primary)),
        child: child!,
      ),
    );
    if (d != null) setState(() => _foundationPruningDate = d);
  }

  Future<void> _pickFruitPruningDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _fruitPruningDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
            colorScheme:
                const ColorScheme.light(primary: AppColors.primary)),
        child: child!,
      ),
    );
    if (d != null) setState(() => _fruitPruningDate = d);
  }

  Future<void> _onMapDone(List<LatLng> polygon, String? locationLabel) async {
    setState(() { _loading = true; _error = null; });

    final dateStr = DateFormat('yyyy-MM-dd').format(_plantDate);
    final foundationPruningStr = _foundationPruningDate != null
        ? DateFormat('yyyy-MM-dd').format(_foundationPruningDate!)
        : null;
    final fruitPruningStr = _fruitPruningDate != null
        ? DateFormat('yyyy-MM-dd').format(_fruitPruningDate!)
        : null;
    // Prefer a farmer-entered name; otherwise build one from the crop AND
    // the resolved place name, so plots are actually identifiable later —
    // "Wheat — Hirdi, Samudrapur" instead of just "New Plot".
    final name = _plotName.text.trim().isNotEmpty
        ? _plotName.text.trim()
        : locationLabel != null && locationLabel.isNotEmpty
            ? '${_cropType.isNotEmpty ? _cropType : "New"} — $locationLabel'
            : '${_cropType.isNotEmpty ? _cropType : "New"} Plot';

    // Compute center and polygon coords from LatLng points
    final avgLat = polygon.map((p) => p.latitude).reduce((a, b) => a + b) /
        polygon.length;
    final avgLng = polygon.map((p) => p.longitude).reduce((a, b) => a + b) /
        polygon.length;
    final center = [avgLat, avgLng];
    final polygonCoords =
        polygon.map((p) => [p.latitude, p.longitude]).toList();

    // FIX 9: Correct area using Shoelace + EPSG:3857 projection
    final areaMetrics = PlotAreaCalculator.calculateFromLatLng(polygon);
    final areaLabel = areaMetrics?.displayLabel ?? '0.00 Ac';

    try {
      String? serverPlotId;
      String? serverCropId;

      // Use prop farmerId first, then fall back to globally stored one
      final fid = widget.farmerId ?? ApiService.farmerId;

      if (fid != null) {
        final soilMap = _soilPresets[_soilType]!;
        final result = await ApiService.addPlot(
          farmerId: fid,
          name: name,
          center: center,
          polygon: polygonCoords,
          soilDetails: {
            'soil_type': _soilType,
            'sand': soilMap['sand'],
            'silt': soilMap['silt'],
            'clay': soilMap['clay'],
          },
          cropType: _cropType.isNotEmpty ? _cropType : null,
          cropVariety: _cropVariety.isNotEmpty ? _cropVariety : null,
          plantationDate: dateStr,
          foundationPruningDate: foundationPruningStr,
          fruitPruningDate: fruitPruningStr,
          irrigationType: _irrigation,
          areaLabel: areaLabel,
          areaM2: areaMetrics?.sqm,
          areaAcres: areaMetrics?.acres,
          areaHectares: areaMetrics?.hectares,
          rowSpacingM: _rowSpacingM > 0 ? _rowSpacingM : null,
          plantSpacingM: _plantSpacingM > 0 ? _plantSpacingM : null,
        );
        serverPlotId = result['id']?.toString();
        final crops = result['crops'];
        if (crops is List && crops.isNotEmpty && crops.first is Map) {
          final firstCrop = Map<String, dynamic>.from(crops.first as Map);
          serverCropId =
              (firstCrop['crop_id'] ??
                      firstCrop['farmer_crop_id'] ??
                      firstCrop['id'])
                  ?.toString();
        }
        serverCropId ??= result['crop_id']?.toString();
        final cropDetails = result['crop_details'];
        if (serverCropId == null && cropDetails is Map) {
          serverCropId =
              (cropDetails['crop_id'] ??
                      cropDetails['farmer_crop_id'] ??
                      cropDetails['id'])
                  ?.toString();
        }
        // Removed the follow-up soil PATCH that used to run here — it
        // was a defensive workaround ("in case addPlot doesn't persist
        // it") for uncertainty about whether the create endpoint
        // actually saved soil_details. Backend team has since confirmed
        // this should be exactly one request with plot info, crop info,
        // and soil all included — which addPlot above now does. Not
        // deleting ApiService.updatePlotSoil() itself, just not calling
        // it here anymore, in case it's still useful for editing an
        // existing plot's soil separately later.
      }

      // ✅ MIXPANEL: Track plot addition
      if (serverPlotId != null) {
        try {
          await MixpanelEvents.trackPlotAddition(
            plotId: serverPlotId,
            plotName: name,
            cropType: _cropType.isNotEmpty ? _cropType : 'Not specified',
            areaInHectares: areaMetrics?.hectares ?? 0.0,
            soilType: _soilType,
          );

          await MixpanelEvents.trackFeatureUsed(
            featureName: 'Add Plot',
            featureCategory: 'Plot Management',
            additionalData: {
              'Crop Variety': _cropVariety,
              'Irrigation Type': _irrigation,
              'Plantation Date': dateStr,
              'Has Location': locationLabel != null && locationLabel.isNotEmpty,
              'Area (acres)': areaMetrics?.acres ?? 0.0,
            },
          );
        } catch (e) {
          // Don't block plot creation if analytics fails
          debugPrint('Mixpanel tracking error: $e');
        }
      }

      // Pass everything back — main.dart will re-fetch the full list
      final completeData = {
        'name':            name,
        'cropType':        _cropType,
        'cropVariety':     _cropVariety,
        'plantationDate':  dateStr,
        'foundationPruningDate': foundationPruningStr,
        'fruitPruningDate':      fruitPruningStr,
        'irrigationType':  _irrigation,
        'polygon':         polygon,
        'plot_id':         serverPlotId,
        'cropId':          serverCropId,
        'area':            areaLabel,
        'rowSpacingM':     _rowSpacingM,
        'plantSpacingM':   _plantSpacingM,
        'soilType':        _soilType,
        'sandPct':         _soilPresets[_soilType]!['sand'],
        'siltPct':         _soilPresets[_soilType]!['silt'],
        'clayPct':         _soilPresets[_soilType]!['clay'],
        'location':        locationLabel,
      };

      // ✅ MIXPANEL: Track plot addition
      if (serverPlotId != null) {
        try {
          await MixpanelEvents.trackPlotAddition(
            plotId: serverPlotId,
            plotName: name,
            cropType: _cropType.isNotEmpty ? _cropType : 'Not specified',
            areaInHectares: areaMetrics?.hectares ?? 0.0,
            soilType: _soilType,
          );

          // Track feature usage
          await MixpanelEvents.trackFeatureUsed(
            featureName: 'Add Plot',
            featureCategory: 'Plot Management',
            additionalData: {
              'Crop Variety': _cropVariety,
              'Irrigation Type': _irrigation,
              'Plantation Date': dateStr,
              'Has Location': locationLabel != null && locationLabel.isNotEmpty,
              'Area (acres)': areaMetrics?.acres ?? 0.0,
            },
          );
        } catch (e) {
          // Don't block plot creation if analytics fails
          debugPrint('Mixpanel tracking error: $e');
        }
      }

      widget.onComplete(completeData);
    } catch (e) {
      setState(() {
        _loading = false;
        _error = ApiService.friendlyError(e);
        _showMap = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_showMap) {
      return MapPlotScreen(
        title: 'Draw Your Plot',
        onComplete: _loading ? (_, __) {} : _onMapDone,
        onBack: () => setState(() => _showMap = false),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Stack(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 0, 28, 0),
            child: Form(
              key: _key,
              child: ListView(children: [
                const SizedBox(height: 72),

                // ─── Header ─────────────────────────────────────────
                Row(children: [
                  Container(
                    width: 44, height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.greenLight,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.add_location_alt_outlined,
                        color: AppColors.primary, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(AppStrings.of(context).newPlot,
                            style: const TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w900,
                                color: AppColors.textDark,
                                letterSpacing: -0.5)),
                        Text(AppStrings.of(context).addCropDetails,
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textLight,
                                letterSpacing: 2)),
                      ],
                    ),
                  ),
                ]),
                const SizedBox(height: 32),

                // ─── Error banner ────────────────────────────────────
                if (_error != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.red.shade200)),
                    child: Row(children: [
                      const Icon(Icons.error_outline,
                          color: Colors.red, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TX(_error!,
                            style: TextStyle(
                                color: Colors.red.shade700, fontSize: 14)),
                      ),
                    ]),
                  ),

                // ─── Plot Name ───────────────────────────────────────
                LabeledField(
                  label: tr('Plot Name'),
                  controller: _plotName,
                  hint: tr('e.g. North Wheat Field'),
                ),
                const SizedBox(height: 20),

                // ─── Crop Type (optional) ──────────────────────────────
                AutocompleteSearchField(
                  label: tr('Crop Type (Optional)'),
                  hint: tr("Leave blank if you haven't planted yet"),
                  suggestions: commonCrops,
                  onSelected: (v) => setState(() {
                    _cropType = v;
                    _cropVariety = '';
                    if (classifyCropFamily(v, _plotName.text) != CropFamily.grape) {
                      _foundationPruningDate = null;
                      _fruitPruningDate = null;
                    }
                  }),
                  initial: _cropType,
                ),
                if (_cropType.isEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(children: [
                      const Icon(Icons.eco_outlined, size: 18, color: AppColors.primary),
                      const SizedBox(width: 8),
                      Expanded(child: TX(
                          tr("No crop yet? We'll analyze your field's soil and "
                              'conditions and suggest what to plant.'),
                          style: const TextStyle(fontSize: 12.5, color: AppColors.primary))),
                    ]),
                  ),
                ],
                const SizedBox(height: 20),

                // ─── Crop Variety — only relevant once a crop is chosen ──
                if (_cropType.isNotEmpty) ...[
                  AutocompleteSearchField(
                    label: tr('Crop Variety'),
                    hint: tr('Type to search variety...'),
                    suggestions: commonVarieties.containsKey(_cropType)
                        ? commonVarieties[_cropType]!
                        : commonVarieties.values
                            .expand((v) => v)
                            .toSet()
                            .toList(),
                    onSelected: (v) => setState(() => _cropVariety = v),
                    initial: _cropVariety,
                  ),
                  const SizedBox(height: 20),
                ],

                // ─── Plantation Date ─────────────────────────────────
                Column(crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 8, bottom: 8),
                    child: Text(AppStrings.of(context).plantationDate,
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: AppColors.textLight,
                            letterSpacing: 1.5)),
                  ),
                  GestureDetector(
                    onTap: _pickDate,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 16),
                      decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                              color: AppColors.borderLight, width: 2)),
                      child: Row(children: [
                        const Icon(Icons.calendar_today,
                            size: 18, color: AppColors.textLight),
                        const SizedBox(width: 12),
                        TX(
                          DateFormat('dd-MM-yyyy').format(_plantDate),
                          style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppColors.textDark),
                        ),
                        const Spacer(),
                        const Icon(Icons.chevron_right,
                            color: AppColors.textLight, size: 20),
                      ]),
                    ),
                  ),
                ]),
                const SizedBox(height: 20),

                // ─── Pruning Dates (Grapes only) ──────────────────────
                // The stage calendar needs these to anchor the CURRENT
                // season — for an established vine, Plantation Date can
                // be years stale, but a vineyard is re-pruned every year,
                // so these two dates are what actually place the plot in
                // its yearly growth cycle.
                if (_isGrapes) ...[
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.borderLight, width: 1.5),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        const TX('🍇', style: TextStyle(fontSize: 18)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TX(tr('Pruning Dates'),
                              style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.textDark,
                                  letterSpacing: 0.5)),
                        ),
                      ]),
                      const SizedBox(height: 4),
                      TX(
                        tr('Used to build this vineyard\'s growth-stage calendar. '
                            'Leave blank if you haven\'t pruned yet — you can add these later.'),
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade500, height: 1.4),
                      ),
                      const SizedBox(height: 14),
                      _PruningDateField(
                        label: tr('Foundation Pruning Date'),
                        date: _foundationPruningDate,
                        onTap: _pickFoundationPruningDate,
                        onClear: () => setState(() => _foundationPruningDate = null),
                      ),
                      const SizedBox(height: 12),
                      _PruningDateField(
                        label: tr('Fruit Pruning Date'),
                        date: _fruitPruningDate,
                        onTap: _pickFruitPruningDate,
                        onClear: () => setState(() => _fruitPruningDate = null),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 20),
                ],

                // ─── Irrigation ──────────────────────────────────────
                IrrigationSelector(
                  options: irrigationTypes,
                  selected: _irrigation,
                  onSelect: (v) => setState(() => _irrigation = v),
                ),
                const SizedBox(height: 20),

                // ─── Soil Type ───────────────────────────────────────
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(
                    padding: EdgeInsets.only(left: 8, bottom: 8),
                    child: TX('SOIL TYPE',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                            color: AppColors.textLight, letterSpacing: 1.5)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppColors.borderLight, width: 2)),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _soilType,
                        isExpanded: true,
                        icon: const Icon(Icons.expand_more, color: AppColors.textLight),
                        style: const TextStyle(fontWeight: FontWeight.w700,
                            color: AppColors.textDark, fontSize: 15),
                        items: _soilPresets.keys.map((soil) => DropdownMenuItem(
                          value: soil,
                          child: TX(soil),
                        )).toList(),
                        onChanged: (v) => setState(() => _soilType = v ?? _soilType),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: TX(
                      () {
                        final s = _soilPresets[_soilType]!;
                        return 'Sand ${s['sand']}%  ·  Silt ${s['silt']}%  ·  Clay ${s['clay']}%';
                      }(),
                      style: TextStyle(fontSize: 13, color: Colors.grey.shade500,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ]),
                const SizedBox(height: 28),

                // ─── Crop Spacing ─────────────────────────────────────
                CropSpacingSection(
                  rowSpacingM:   _rowSpacingM,
                  plantSpacingM: _plantSpacingM,
                  cropType:      _cropType,
                  onChanged: (row, plant) => setState(() {
                    _rowSpacingM   = row;
                    _plantSpacingM = plant;
                  }),
                ),
                const SizedBox(height: 32),

                // ─── API info chip ───────────────────────────────────
                if (widget.farmerId != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 20),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.greenLight,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                          color: AppColors.primary.withOpacity(0.2)),
                    ),
                    child: Row(children: [
                      const Icon(Icons.cloud_done_outlined,
                          color: AppColors.primary, size: 16),
                      const SizedBox(width: 8),
                      Text(
                        '${tr('Will sync to server (Farmer #')}${widget.farmerId})',
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary),
                      ),
                    ]),
                  ),

                // ─── Submit ──────────────────────────────────────────
                PrimaryButton(
                  label: tr('Draw Plot on Map'),
                  loading: _loading,
                  icon: Icons.map_outlined,
                  onTap: () {
                    // Crop type is now optional — backend supports
                    // registering a plot with no crop yet, so the farmer
                    // can add one later once we've analyzed the field and
                    // suggested what to plant. No validation blocks this.
                    setState(() {
                      _error = null;
                      _showMap = true;
                    });
                  },
                ),
                const SizedBox(height: 40),
              ]),
            ),
          ),

          // Back button on top of everything
          Positioned(
            top: 8, left: 16,
            child: BackCircleButton(onTap: widget.onBack),
          ),
        ]),
      ),
    );
  }
}

// ── Single pruning-date picker row (Grapes only) ──────────────────────────
// Compact date row: tap to pick, shows "Not set" when empty, and an "x" to
// clear once a date is chosen — matches the app's optional-field pattern.

class _PruningDateField extends StatelessWidget {
  final String label;
  final DateTime? date;
  final VoidCallback onTap;
  final VoidCallback onClear;

  const _PruningDateField({
    required this.label,
    required this.date,
    required this.onTap,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 6),
        child: TX(label,
            style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: AppColors.textLight,
                letterSpacing: 0.8)),
      ),
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.borderLight, width: 1.5),
          ),
          child: Row(children: [
            Icon(Icons.calendar_today, size: 16,
                color: date != null ? AppColors.primary : AppColors.textLight),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                date != null ? DateFormat('dd-MM-yyyy').format(date!) : tr('Not set'),
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: date != null ? AppColors.textDark : Colors.grey.shade400),
              ),
            ),
            if (date != null)
              GestureDetector(
                onTap: onClear,
                child: Icon(Icons.close_rounded, size: 16, color: Colors.grey.shade400),
              )
            else
              const Icon(Icons.chevron_right, color: AppColors.textLight, size: 18),
          ]),
        ),
      ),
    ]);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  SPACING SECTION WIDGET
//
//  Lets the farmer enter row spacing and plant spacing in centimetres.
//  Shows crop-specific suggested defaults so the farmer knows what to
//  expect, and converts cm → metres before passing back to the parent.
//
//  Visual design:
//    • Labelled section header with a ruler icon
//    • Suggested default chips (tap to autofill)
//    • Two side-by-side number inputs (row gap | plant gap)
//    • Live preview bar showing relative spacing scale
//    • Hint text: "Leave blank to use crop defaults"
// ═══════════════════════════════════════════════════════════════════════════

/// Format metres for display / API: at most 2 decimals, strip trailing zeros.
String _formatMetres(double m) {
  final rounded = double.parse(m.toStringAsFixed(2));
  return rounded == rounded.roundToDouble()
      ? rounded.round().toString()
      : rounded.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}

/// Shared crop spacing editor (spacing_a / spacing_b in metres).
/// Used by Add Plot and first-field registration → `crop_details.spacing_*`.
class CropSpacingSection extends StatefulWidget {
  final double rowSpacingM;
  final double plantSpacingM;
  final String cropType;
  final void Function(double rowM, double plantM) onChanged;

  const CropSpacingSection({
    super.key,
    required this.rowSpacingM,
    required this.plantSpacingM,
    required this.cropType,
    required this.onChanged,
  });

  /// Client-side rule matching the register API (0–999.99, ≤2 decimals).
  /// Empty is allowed (omit / null). Returns an error string or null.
  static String? validateMetresField(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(t)) {
      return 'Use a number 0–999.99 (max 2 decimals)';
    }
    final v = double.tryParse(t);
    if (v == null) return 'Enter a valid number';
    if (v < 0 || v > 999.99) return 'Must be between 0 and 999.99 m';
    return null;
  }

  /// Parses optional metres for the API. Empty / 0 → null (omit).
  static double? parseMetresForApi(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    if (validateMetresField(t) != null) return null;
    final v = double.parse(t);
    if (v <= 0) return null;
    return double.parse(v.toStringAsFixed(2));
  }

  @override
  State<CropSpacingSection> createState() => _CropSpacingSectionState();
}

class _CropSpacingSectionState extends State<CropSpacingSection> {
  late TextEditingController _rowCtrl;
  late TextEditingController _plantCtrl;
  bool _expanded = false;
  String? _rowError;
  String? _plantError;

  // Suggested spacings in metres (spacing_a = row, spacing_b = plant).
  static const Map<String, (double, double)> _suggestions = {
    'wheat':      (0.21, 0.09),
    'rice':       (0.24, 0.15),
    'corn':       (0.76, 0.24),
    'maize':      (0.76, 0.24),
    'cotton':     (0.91, 0.61),
    'soybean':    (0.46, 0.06),
    'sugarcane':  (0.91, 0.61),
    'potato':     (0.61, 0.30),
    'onion':      (0.15, 0.09),
    'tomato':     (0.61, 0.46),
    'cabbage':    (0.61, 0.46),
    'cauliflower':(0.61, 0.49),
    'sunflower':  (0.91, 0.30),
    'mustard':    (0.30, 0.09),
    'chickpea':   (0.30, 0.09),
    'groundnut':  (0.30, 0.09),
    'sesame':     (0.30, 0.09),
    'marigold':   (0.46, 0.30),
    'grape':      (3.05, 1.01),
  };

  (double, double) get _suggested {
    final s = widget.cropType.toLowerCase();
    for (final entry in _suggestions.entries) {
      if (s.contains(entry.key)) return entry.value;
    }
    return (1.0, 0.5); // generic default metres
  }

  @override
  void initState() {
    super.initState();
    _rowCtrl = TextEditingController(
        text: widget.rowSpacingM > 0 ? _formatMetres(widget.rowSpacingM) : '');
    _plantCtrl = TextEditingController(
        text: widget.plantSpacingM > 0
            ? _formatMetres(widget.plantSpacingM)
            : '');
  }

  @override
  void dispose() {
    _rowCtrl.dispose();
    _plantCtrl.dispose();
    super.dispose();
  }

  void _notify() {
    final rowErr = CropSpacingSection.validateMetresField(_rowCtrl.text);
    final plantErr = CropSpacingSection.validateMetresField(_plantCtrl.text);
    setState(() {
      _rowError = rowErr;
      _plantError = plantErr;
    });
    final rowM = rowErr == null
        ? (double.tryParse(_rowCtrl.text.trim()) ?? 0)
        : widget.rowSpacingM;
    final plantM = plantErr == null
        ? (double.tryParse(_plantCtrl.text.trim()) ?? 0)
        : widget.plantSpacingM;
    if (rowErr == null && plantErr == null) {
      widget.onChanged(rowM, plantM);
    }
  }

  void _applyPreset((double, double) preset) {
    _rowCtrl.text = _formatMetres(preset.$1);
    _plantCtrl.text = _formatMetres(preset.$2);
    _notify();
  }

  @override
  Widget build(BuildContext context) {
    final sug = _suggested;
    final rowM = double.tryParse(_rowCtrl.text.trim()) ?? 0;
    final plantM = double.tryParse(_plantCtrl.text.trim()) ?? 0;
    final hasCustom = rowM > 0 || plantM > 0;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(left: 8, bottom: 12),
        child: Row(children: [
          Container(
            width: 32, height: 32,
            decoration: BoxDecoration(
              color: hasCustom
                  ? AppColors.primary.withOpacity(0.12)
                  : Colors.grey.shade100,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.straighten_rounded,
                size: 17,
                color: hasCustom ? AppColors.primary : Colors.grey.shade500),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Text(AppStrings.of(context).cropSpacing,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: AppColors.textLight,
                      letterSpacing: 1.5)),
              TX(
                hasCustom
                    ? '${_formatMetres(rowM)} m × ${_formatMetres(plantM)} m (A × B)'
                    : 'Optional — spacing_a / spacing_b in metres',
                style: TextStyle(
                    fontSize: 13,
                    color: hasCustom
                        ? AppColors.primary
                        : Colors.grey.shade400,
                    fontWeight: FontWeight.w600),
              ),
            ]),
          ),
          GestureDetector(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: _expanded
                    ? AppColors.primary.withOpacity(0.10)
                    : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                TX(_expanded ? 'Hide' : 'Set',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _expanded
                            ? AppColors.primary
                            : Colors.grey.shade600)),
                const SizedBox(width: 4),
                Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: _expanded
                        ? AppColors.primary
                        : Colors.grey.shade500),
              ]),
            ),
          ),
        ]),
      ),

      AnimatedCrossFade(
        duration: const Duration(milliseconds: 250),
        crossFadeState: _expanded
            ? CrossFadeState.showSecond
            : CrossFadeState.showFirst,
        firstChild: const SizedBox.shrink(),
        secondChild: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.borderLight, width: 1.5),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Row(children: [
              Text(AppStrings.of(context).suggestedForCrop,
                  style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textLight,
                      fontWeight: FontWeight.w600)),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => _applyPreset(sug),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: AppColors.greenLight,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: AppColors.primary.withOpacity(0.3)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.auto_fix_high_rounded,
                        size: 12, color: AppColors.primary),
                    const SizedBox(width: 5),
                    Text('${_formatMetres(sug.$1)} × ${_formatMetres(sug.$2)} m',
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primary)),
                  ]),
                ),
              ),
            ]),
            const SizedBox(height: 16),

            Row(children: [
              Expanded(child: _SpacingInput(
                label: tr('Spacing A'),
                hint: _formatMetres(sug.$1),
                icon: Icons.swap_vert_rounded,
                controller: _rowCtrl,
                errorText: _rowError,
                onChanged: (_) => _notify(),
              )),
              const SizedBox(width: 14),
              Expanded(child: _SpacingInput(
                label: tr('Spacing B'),
                hint: _formatMetres(sug.$2),
                icon: Icons.swap_horiz_rounded,
                controller: _plantCtrl,
                errorText: _plantError,
                onChanged: (_) => _notify(),
              )),
            ]),
            const SizedBox(height: 14),

            if (rowM > 0 || plantM > 0)
              _SpacingPreviewBar(
                  rowM: rowM > 0 ? rowM : sug.$1,
                  plantM: plantM > 0 ? plantM : sug.$2),

            const SizedBox(height: 10),
            Row(children: [
              Icon(Icons.info_outline_rounded,
                  size: 12, color: Colors.grey.shade400),
              const SizedBox(width: 6),
              Expanded(
                child: TX(
                  'Enter planting spacing in metres (0–999.99, max 2 decimals). '
                  'Saved as crop_details.spacing_a / spacing_b.',
                  style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey.shade400,
                      height: 1.4),
                ),
              ),
            ]),
          ]),
        ),
      ),
    ]);
  }
}

// ── Single spacing number input ───────────────────────────────────────────

class _SpacingInput extends StatelessWidget {
  final String label;
  final String hint;
  final IconData icon;
  final TextEditingController controller;
  final void Function(String) onChanged;
  final String? errorText;

  const _SpacingInput({
    required this.label,
    required this.hint,
    required this.icon,
    required this.controller,
    required this.onChanged,
    this.errorText,
  });

  @override
  Widget build(BuildContext context) {
    final hasError = errorText != null && errorText!.isNotEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 6),
        child: Row(children: [
          Icon(icon, size: 13, color: AppColors.textLight),
          const SizedBox(width: 4),
          TX(label,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textLight,
                  letterSpacing: 1.2)),
        ]),
      ),
      Container(
        decoration: BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: hasError ? const Color(0xFFC62828) : AppColors.borderLight,
            width: 1.5,
          ),
        ),
        child: Row(children: [
          const SizedBox(width: 14),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textDark),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w400,
                    color: Colors.grey.shade300),
                border: InputBorder.none,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            margin: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text('m',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textLight)),
          ),
        ]),
      ),
      if (hasError)
        Padding(
          padding: const EdgeInsets.only(left: 4, top: 4),
          child: Text(errorText!,
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFC62828))),
        ),
    ]);
  }
}

// ── Live spacing preview — visual dot-grid diagram ────────────────────────

class _SpacingPreviewBar extends StatelessWidget {
  final double rowM;
  final double plantM;

  const _SpacingPreviewBar({required this.rowM, required this.plantM});

  @override
  Widget build(BuildContext context) {
    // Preview scales relative to a typical ~1 m × 0.5 m baseline.
    const baseRowM = 1.0, basePlantM = 0.5;
    final rowScale = (rowM / baseRowM).clamp(0.4, 2.5);
    final plantScale = (plantM / basePlantM).clamp(0.4, 2.5);
    const dotR = 4.0;
    const previewW = 220.0;
    const previewH = 48.0;
    const cols = 8;
    const rows = 3;
    final colStep = (previewW / (cols + 1)) * plantScale;
    final rowStep = (previewH / (rows + 1)) * rowScale;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${tr('Preview  (')}${_formatMetres(rowM)}${tr(' m × ')}${_formatMetres(plantM)}${tr(' m)')}',
          style: TextStyle(
              fontSize: 12,
              color: Colors.grey.shade400,
              fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Container(
        width: double.infinity,
        height: previewH + 8,
        decoration: BoxDecoration(
          color: const Color(0xFF6D4C41).withOpacity(0.15),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: CustomPaint(
          painter: _DotGridPainter(
              cols: cols, rows: rows,
              colStep: colStep, rowStep: rowStep, dotR: dotR),
        ),
      ),
    ]);
  }
}

class _DotGridPainter extends CustomPainter {
  final int cols, rows;
  final double colStep, rowStep, dotR;
  const _DotGridPainter({
    required this.cols, required this.rows,
    required this.colStep, required this.rowStep, required this.dotR,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = AppColors.primary.withOpacity(0.65);
    final shadow = Paint()..color = Colors.black.withOpacity(0.08);
    for (var r = 1; r <= rows; r++) {
      for (var c = 1; c <= cols; c++) {
        final offset = r % 2 == 0 ? colStep * 0.5 : 0.0;
        final x = c * colStep + offset;
        final y = r * rowStep;
        if (x > size.width || y > size.height) continue;
        canvas.drawCircle(Offset(x, y + 1.5), dotR, shadow);
        canvas.drawCircle(Offset(x, y), dotR, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotGridPainter old) =>
      old.cols != cols || old.rows != rows ||
      old.colStep != colStep || old.rowStep != rowStep;
}
