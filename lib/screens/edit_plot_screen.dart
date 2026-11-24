import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import '../constants/app_constants.dart';
import 'map_plot_screen.dart';
import '../utils/mixpanel_events.dart';
import '../widgets/tx.dart';
import '../widgets/crop_field_overlay.dart' show classifyCropFamily, CropFamily;

// ═══════════════════════════════════════════════════════════════════════════
//  EDIT PLOT SCREEN
//
//  What's actually backend-persisted vs local-only, verified against the
//  real API methods in api_service.dart before building this — not
//  assumed:
//
//  - Name + boundary polygon: PUT /api/farmers/plots/{id}/ (renamePlot())
//    already sends both together. Full round-trip support, works today.
//  - Soil type: PATCH /api/farmers/plots/{id}/ (updatePlotSoil()) — this
//    method already existed, confirmed working by the backend team per
//    a comment in add_plot_screen.dart, but was never actually called
//    from anywhere in the app until this screen. The CURRENT soil type
//    also isn't fetched back into FieldModel anywhere, so this can only
//    ever start from a default, not show what's actually saved — a real
//    gap, noted in the UI itself rather than hidden.
//  - Row/plant spacing: NO backend field exists for this at all. Saved
//    to SharedPreferences only — won't survive a reinstall or show up
//    on a different device. Flagged directly in the UI.
//  - Crop type/variety/plantation date/irrigation type: NO update
//    endpoint exists anywhere — only ever settable at plot creation.
//    Not editable here; the UI says so rather than silently omitting it.
//  - Grape foundation/fruit pruning dates (grapes only):
//    PATCH /api/farmers/crops/{crop_id}/pruning-dates/ with the farmer
//    Bearer token. Body sends only changed keys —
//    foundation_pruning_date / fruit_pruning_date as YYYY-MM-DD, or
//    null to clear. Requires FieldModel.cropId from the plots API.
// ═══════════════════════════════════════════════════════════════════════════

class EditPlotScreen extends StatefulWidget {
  final FieldModel field;
  /// Called with the fields that actually changed. The caller (main.dart)
  /// owns the real API calls and the optimistic local update — this
  /// screen only collects what the farmer wants changed.
  final Future<bool> Function({
    required String name,
    required List<List<double>> polygon,
    required List<double> center,
    required String soilType,
    required double rowSpacingM,
    required double plantSpacingM,
    required Map<String, String?> pruningDateChanges,
  }) onSave;

  const EditPlotScreen({super.key, required this.field, required this.onSave});

  @override
  State<EditPlotScreen> createState() => _EditPlotScreenState();
}

class _EditPlotScreenState extends State<EditPlotScreen> {
  static const _soilPresets = {
    'Clay':       {'sand': 23, 'silt': 31, 'clay': 46},
    'Sandy Loam': {'sand': 47, 'silt': 22, 'clay': 31},
    'Clay Loam':  {'sand': 29, 'silt': 34, 'clay': 37},
    'Loam':       {'sand': 51, 'silt': 29, 'clay': 20},
  };

  late final TextEditingController _nameCtrl;
  late final TextEditingController _rowSpacingCtrl;
  late final TextEditingController _plantSpacingCtrl;
  late List<List<double>> _polygon;
  late List<double> _center;
  String _soilType = 'Clay Loam';
  bool _saving = false;
  late final DateTime? _initialFoundationPruningDate;
  late final DateTime? _initialFruitPruningDate;
  DateTime? _foundationPruningDate;
  DateTime? _fruitPruningDate;

  bool get _isGrapes =>
      classifyCropFamily(widget.field.crop, widget.field.name) == CropFamily.grape;

  DateTime? _parseDate(String? value) {
    final parsed = value == null ? null : DateTime.tryParse(value.trim());
    return parsed == null ? null : DateTime(parsed.year, parsed.month, parsed.day);
  }

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Edit Plot');
    _nameCtrl = TextEditingController(text: widget.field.name);
    _rowSpacingCtrl = TextEditingController(
        text: widget.field.rowSpacingM > 0 ? widget.field.rowSpacingM.toString() : '');
    _plantSpacingCtrl = TextEditingController(
        text: widget.field.plantSpacingM > 0 ? widget.field.plantSpacingM.toString() : '');
    _initialFoundationPruningDate = _parseDate(widget.field.foundationPruningDate);
    _initialFruitPruningDate = _parseDate(widget.field.fruitPruningDate);
    _foundationPruningDate = _initialFoundationPruningDate;
    _fruitPruningDate = _initialFruitPruningDate;
    _polygon = widget.field.polygon;
    _center = widget.field.center;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _rowSpacingCtrl.dispose();
    _plantSpacingCtrl.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickPruningDate(DateTime? current) => showDatePicker(
        context: context,
        initialDate: current ?? DateTime.now(),
        firstDate: DateTime(1900),
        lastDate: DateTime(2100),
        builder: (ctx, child) => Theme(
          data: Theme.of(ctx).copyWith(
            colorScheme: const ColorScheme.light(primary: AppColors.primary),
          ),
          child: child!,
        ),
      );

  bool _sameDate(DateTime? a, DateTime? b) =>
      a?.year == b?.year && a?.month == b?.month && a?.day == b?.day;

  Map<String, String?> _pruningDateChanges() {
    final changes = <String, String?>{};
    if (!_sameDate(_initialFoundationPruningDate, _foundationPruningDate)) {
      changes['foundation_pruning_date'] = _foundationPruningDate == null
          ? null
          : DateFormat('yyyy-MM-dd').format(_foundationPruningDate!);
    }
    if (!_sameDate(_initialFruitPruningDate, _fruitPruningDate)) {
      changes['fruit_pruning_date'] = _fruitPruningDate == null
          ? null
          : DateFormat('yyyy-MM-dd').format(_fruitPruningDate!);
    }
    return changes;
  }

  Widget _pruningDateRow({
    required String label,
    required DateTime? date,
    required VoidCallback onPick,
    required VoidCallback onClear,
  }) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onPick,
              icon: const Icon(Icons.calendar_month_rounded),
              label: Align(
                alignment: Alignment.centerLeft,
                child: Text(date == null
                    ? '$label: Select date'
                    : '$label: ${DateFormat('dd MMM yyyy').format(date)}'),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.textDark,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                side: BorderSide(color: Colors.grey.shade300),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Clear $label',
            onPressed: date == null ? null : onClear,
            icon: const Icon(Icons.clear_rounded),
          ),
        ]),
      );

  Future<void> _redrawBoundary() async {
    final initialPoints = _polygon.map((p) => LatLng(p[0], p[1])).toList();
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MapPlotScreen(
        title: 'Redraw Boundary',
        initialPoints: initialPoints,
        onBack: () => Navigator.of(context).pop(),
        onComplete: (points, _) {
          final newPolygon = points.map((p) => [p.latitude, p.longitude]).toList();
          final lat = points.map((p) => p.latitude).reduce((a, b) => a + b) / points.length;
          final lng = points.map((p) => p.longitude).reduce((a, b) => a + b) / points.length;
          setState(() { _polygon = newPolygon; _center = [lat, lng]; });
          Navigator.of(context).pop();
        },
      ),
    ));
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: TX('Plot name cannot be empty')));
      return;
    }
    final pruningDateChanges = _isGrapes ? _pruningDateChanges() : <String, String?>{};
    if (pruningDateChanges.isNotEmpty &&
        (widget.field.cropId == null || widget.field.cropId!.trim().isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: TX('Could not save pruning dates because this crop has no backend crop ID.'),
      ));
      return;
    }
    setState(() => _saving = true);
    final ok = await widget.onSave(
      name: _nameCtrl.text.trim(),
      polygon: _polygon,
      center: _center,
      soilType: _soilType,
      rowSpacingM: double.tryParse(_rowSpacingCtrl.text.trim()) ?? 0.0,
      plantSpacingM: double.tryParse(_plantSpacingCtrl.text.trim()) ?? 0.0,
      pruningDateChanges: pruningDateChanges,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const TX('Could not save changes — please check your connection and try again.'),
        backgroundColor: Colors.red.shade700,
      ));
    }
  }

  Widget _sectionLabel(String text, {String? note}) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TX(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
          color: AppColors.textLight, letterSpacing: 0.8)),
      if (note != null)
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: TX(note, style: TextStyle(fontSize: 11, color: Colors.orange.shade800, height: 1.3)),
        ),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0.5,
        title: const TX('Edit Plot', style: TextStyle(color: AppColors.textDark, fontWeight: FontWeight.w800)),
        iconTheme: const IconThemeData(color: AppColors.textDark),
      ),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        _sectionLabel('PLOT NAME'),
        TextField(
          controller: _nameCtrl,
          decoration: InputDecoration(
            filled: true, fillColor: Colors.grey.shade50,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),

        _sectionLabel('BOUNDARY'),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: Colors.grey.shade50, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(Icons.crop_free_rounded, color: Colors.grey.shade600, size: 20),
            const SizedBox(width: 10),
            Expanded(child: TX('${_polygon.length} boundary points',
                style: const TextStyle(fontSize: 13, color: AppColors.textMedium))),
            TextButton(onPressed: _redrawBoundary, child: const TX('Redraw')),
          ]),
        ),

        _sectionLabel('SOIL TYPE',
            note: '⚠ The current saved soil type isn\'t fetched back from the server anywhere '
                'in the app yet, so this starts from a default rather than your actual saved '
                'value — picking one here will still correctly save it going forward.'),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(color: Colors.grey.shade50, borderRadius: BorderRadius.circular(12)),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _soilType,
              isExpanded: true,
              items: _soilPresets.keys.map((s) => DropdownMenuItem(value: s, child: TX(s))).toList(),
              onChanged: (v) => setState(() => _soilType = v ?? _soilType),
            ),
          ),
        ),

        _sectionLabel('ROW & PLANT SPACING (metres)',
            note: '⚠ No backend field exists for spacing yet — this is saved on this device '
                'only, and won\'t appear if you log in on another device or reinstall the app.'),
        Row(children: [
          Expanded(child: TextField(
            controller: _rowSpacingCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Row spacing', filled: true, fillColor: Colors.grey.shade50,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          )),
          const SizedBox(width: 12),
          Expanded(child: TextField(
            controller: _plantSpacingCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Plant spacing', filled: true, fillColor: Colors.grey.shade50,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          )),
        ]),

        if (_isGrapes) ...[
          _sectionLabel(
            'GRAPE PRUNING DATES',
            note: widget.field.cropId == null || widget.field.cropId!.trim().isEmpty
                ? 'This crop is missing its backend crop ID, so pruning dates cannot be saved yet.'
                : 'Only changed dates are sent. Clear a date to remove it.',
          ),
          _pruningDateRow(
            label: 'Foundation pruning',
            date: _foundationPruningDate,
            onPick: () async {
              final picked = await _pickPruningDate(_foundationPruningDate);
              if (picked != null) setState(() => _foundationPruningDate = picked);
            },
            onClear: () => setState(() => _foundationPruningDate = null),
          ),
          _pruningDateRow(
            label: 'Fruit pruning',
            date: _fruitPruningDate,
            onPick: () async {
              final picked = await _pickPruningDate(_fruitPruningDate);
              if (picked != null) setState(() => _fruitPruningDate = picked);
            },
            onClear: () => setState(() => _fruitPruningDate = null),
          ),
        ],

        _sectionLabel('NOT EDITABLE HERE',
            note: 'Crop type, variety, plantation date, and irrigation type have no update '
                'capability on the backend yet — only settable when a plot is first created.'),

        const SizedBox(height: 28),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary, foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const TX('Save Changes', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
      ]),
    );
  }
}
