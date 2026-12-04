import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import 'package:intl/intl.dart';
import '../constants/app_constants.dart';
import '../services/diary_service.dart';
import '../services/diary_pdf_service.dart';
import '../services/crop_stage_api.dart';
import '../services/crop_stage_overrides.dart';
import '../widgets/crop_field_overlay.dart' show classifyCropFamily, CropFamily;
import 'day_diary_screen.dart';

import '../widgets/tx.dart';
import '../utils/mixpanel_events.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  DIARY CALENDAR — the Profile entry point for the farmer's personal diary.
//  A clean month calendar; days with recorded activity show small colored
//  dots (one per category, capped at 3). Tapping a date opens that day's
//  diary. Live market prices and alert notifications never appear here —
//  they're recorded elsewhere in the app.
//
//  A "Normal / Stages" toggle switches the same calendar into a growth-
//  stage view for the plot that was passed in. GRAPES ONLY, by convention
//  — this is kept as a client-side gate (see _plotIsGrapes below) so the
//  toggle only does anything for a plot the app already treats as a
//  vineyard. The stage API itself (cropeye-grapes-admin) takes only a
//  plot_name, no crop at all — it's a different, dedicated grapes-only
//  service from the rest of this app's plot-layer host.
//  Each date in Stages mode shows which stage it falls in right on the
//  cell, plus a note icon when a task has been added for that stage.
//  Every stage's dates, duration and task note are farmer-editable — the
//  API models a typical season, but real fields drift from it.
// ═══════════════════════════════════════════════════════════════════════════

enum _CalendarMode { normal, stages }

/// A stage after merging in any farmer-made override — what the UI
/// actually renders and edits against.
class _EffectiveStage {
  final int order;
  final String name;
  final DateTime? startDate;
  final int durationDays;
  final String note;
  final bool hasOverride;
  bool isCurrent = false;

  _EffectiveStage({
    required this.order,
    required this.name,
    required this.startDate,
    required this.durationDays,
    required this.note,
    required this.hasOverride,
  });

  String get displayDate =>
      startDate != null ? DateFormat('dd MMM yyyy').format(startDate!) : '';

  DateTime? get endDateExclusive =>
      startDate?.add(Duration(days: durationDays));

  bool coversDate(DateTime day) {
    final s = startDate;
    if (s == null) return false;
    final d = DateTime(day.year, day.month, day.day);
    final start = DateTime(s.year, s.month, s.day);
    final end = endDateExclusive!;
    return !d.isBefore(start) &&
        d.isBefore(DateTime(end.year, end.month, end.day));
  }

  /// Short label that fits on a calendar cell, e.g. "Shoot Dev" from
  /// "Shoot Development" — first word kept whole, trimmed to 9 chars.
  String get shortLabel {
    final first = name.trim().split(RegExp(r'\s+')).first;
    return first.length > 9 ? first.substring(0, 9) : first;
  }
}

class DiaryCalendarScreen extends StatefulWidget {
  const DiaryCalendarScreen(
      {super.key, this.field, this.startInStagesMode = false});

  /// The plot this calendar belongs to. Only used for the "Stages" toggle —
  /// the diary itself (Normal mode) is account-wide, not plot-scoped.
  final FieldModel? field;

  /// Opens straight into the Stages tab (e.g. deep-linked from a "current
  /// stage" shortcut elsewhere) instead of the default Normal diary view.
  final bool startInStagesMode;

  @override
  State<DiaryCalendarScreen> createState() => _DiaryCalendarScreenState();
}

class _DiaryCalendarScreenState extends State<DiaryCalendarScreen> {
  static const _green = AppColors.primary;
  static const _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  static const _weekdayLetters = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];

  // Distinct, readable colors cycled per stage order so neighbouring
  // stages never share a hue.
  static const List<Color> _stagePalette = [
    Color(0xFF2E7D32),
    Color(0xFF0288D1),
    Color(0xFFEF6C00),
    Color(0xFF8E24AA),
    Color(0xFFC62828),
    Color(0xFF00838F),
    Color(0xFF9E9D24),
    Color(0xFF5D4037),
    Color(0xFF3949AB),
    Color(0xFF00695C),
    Color(0xFFAD1457),
    Color(0xFF6D4C41),
  ];

  DateTime _visibleMonth = DateTime(DateTime.now().year, DateTime.now().month);
  Map<int, Set<DiaryCategory>> _dayCategories = {};
  int _monthEntryCount = 0;
  bool _loading = true;
  bool _exporting = false;

  _CalendarMode _mode = _CalendarMode.normal;
  bool _stagesLoading = false;
  String? _stagesError;
  bool _stagesErrorIsNotGrapes = false;
  // What was actually sent on the last attempt -- shown on the error card
  // so this is diagnosable by looking at the app itself, without needing
  // Chrome DevTools / Network tab to see what the request looked like.
  String? _lastRequestDebug;
  CropStagesResult? _stagesResult;
  Map<int, CropStageOverride> _overrides = {};
  List<_EffectiveStage> _effectiveStages = [];

  // Stages are GRAPES ONLY — the /grapes_stages API itself enforces this
  // and rejects every other crop with a 4xx. classifyCropFamily() is the
  // same crop-name matcher the rest of the app already uses (handles
  // "grapes", "vineyard", "angur", "draksha", etc.), so this agrees with
  // however the app elsewhere decides a plot is a grape plot.
  bool get _plotIsGrapes =>
      widget.field != null &&
      classifyCropFamily(widget.field!.crop, widget.field!.name) ==
          CropFamily.grape;

  String get _plotKey {
    final f = widget.field;
    if (f == null) return '';
    final p = f.plotNameForAnalysis.trim();
    return p.isNotEmpty ? p : f.name.trim();
  }

  Color _colorForOrder(int order) =>
      _stagePalette[(order - 1) % _stagePalette.length];

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Diary Calendar');
    _loadMonth();
    if (widget.startInStagesMode && _plotIsGrapes) {
      _mode = _CalendarMode.stages;
      _loadStages();
    }
  }

  Future<void> _loadMonth() async {
    setState(() => _loading = true);
    final byDay = await DiaryService.categoriesByDayInMonth(_visibleMonth);
    final count = byDay.values.fold<int>(0, (sum, cats) => sum + cats.length);
    if (!mounted) return;
    setState(() {
      _dayCategories = byDay;
      _monthEntryCount = count;
      _loading = false;
    });
  }

  void _changeMonth(int delta) {
    setState(() => _visibleMonth =
        DateTime(_visibleMonth.year, _visibleMonth.month + delta));
    _loadMonth();
  }

  Future<void> _openDay(DateTime day) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DayDiaryScreen(
        date: day,
        plot: widget.field?.plotNameForAnalysis,
      ),
    ));
    _loadMonth(); // reflect any edits made in the day view
  }

  Future<void> _exportMonth() async {
    setState(() => _exporting = true);
    try {
      final saved =
          await DiaryPdfService.export(DiaryReportRange.month, _visibleMonth);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX('Farm report saved to ${saved.locationLabel}'),
          duration: const Duration(seconds: 4),
        ));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: TX('Could not save the PDF to this phone. Please try again.')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  // ── Mode toggle ──────────────────────────────────────────────────────────
  void _setMode(_CalendarMode mode) {
    if (mode == _mode) return;
    setState(() => _mode = mode);
    // Only reach for the network once the plot actually has a crop name —
    // an empty/unregistered plot has nothing to fetch.
    if (mode == _CalendarMode.stages &&
        _plotIsGrapes &&
        _stagesResult == null &&
        !_stagesLoading) {
      _loadStages();
    }
  }

  Future<void> _loadStages({bool forceRefresh = false}) async {
    final field = widget.field;
    if (field == null || !_plotIsGrapes) return;
    setState(() {
      _stagesLoading = true;
      _stagesError = null;
      _stagesErrorIsNotGrapes = false;
      _lastRequestDebug = null;
    });
    try {
      final plotName = _plotKey;
      final sanitized = CropStageApi.sanitizePlotId(plotName);
      // The real grapes-admin API only takes plot_name -- no crop/variety
      // needed at all, and it manages its own pruning-date records
      // server-side (GET /grapes-schedule/{plot} internally), independent
      // of whatever this app's farmer-backend has on file for the plot.
      _lastRequestDebug = 'plot_name sent: $sanitized'
          '${sanitized != plotName.trim() ? ' (sanitized from "$plotName")' : ''}';

      final results = await Future.wait([
        CropStageApi.fetchStages(
            plotName: plotName, forceRefresh: forceRefresh),
        CropStageOverrides.loadForPlot(plotName),
      ]);
      if (!mounted) return;
      setState(() {
        _stagesResult = results[0] as CropStagesResult;
        _overrides = results[1] as Map<int, CropStageOverride>;
        _effectiveStages = _buildEffectiveStages();
        _stagesLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stagesError = e.toString();
        // Server-side safety net: this should be unreachable since
        // _plotIsGrapes already gates the call above, but a stale/cached
        // field object could still disagree with the server.
        _stagesErrorIsNotGrapes =
            e is CropStageApiException && e.isNotGrapesPlot;
        _stagesLoading = false;
      });
    }
  }

  _EffectiveStage _toEffectiveStage(GrapesStage s) {
    final ov = _overrides[s.stageNumber];
    return _EffectiveStage(
      order: s.stageNumber,
      name: s.stageName,
      startDate: ov?.startDate ?? s.startDate,
      durationDays: ov?.durationDays ?? s.durationDays,
      note: ov?.note ?? '',
      hasOverride: ov != null && !ov.isEmpty,
    );
  }

  List<_EffectiveStage> _buildEffectiveStages() {
    final result = _stagesResult;
    if (result == null) return [];
    final now = DateTime.now();

    // The full per-stage list (`stages`) isn't guaranteed by the API spec
    // -- when it's missing, degrade to just the one `current_stage` so the
    // UI still has something to show, rather than going blank.
    List<_EffectiveStage> list;
    if (result.stages.isNotEmpty) {
      list = result.stages.map(_toEffectiveStage).toList()
        ..sort((a, b) => a.order.compareTo(b.order));
    } else if (result.currentStage != null) {
      list = [_toEffectiveStage(result.currentStage!)];
    } else {
      list = [];
    }

    // Re-derive "current" from today's date against the (possibly edited)
    // boundaries, rather than trusting the API's status field — an
    // override can move a stage's dates across today.
    _EffectiveStage? current;
    for (final e in list) {
      if (e.coversDate(now)) {
        current = e;
        break;
      }
    }
    if (current == null && list.isNotEmpty) {
      final currentOrder = result.currentStage?.stageNumber;
      current = list.cast<_EffectiveStage?>().firstWhere(
            (e) => e!.order == currentOrder,
            orElse: () => list.first,
          );
    }
    for (final e in list) {
      e.isCurrent = identical(e, current);
    }
    return list;
  }

  _EffectiveStage? _stageForDate(DateTime date) {
    for (final s in _effectiveStages) {
      if (s.coversDate(date)) return s;
    }
    return null;
  }

  Future<void> _saveOverride(
    _EffectiveStage stage, {
    required DateTime? startDate,
    required int durationDays,
    required String note,
  }) async {
    await CropStageOverrides.saveOverride(
      _plotKey,
      order: stage.order,
      startDate: startDate,
      durationDays: durationDays,
      note: note,
    );
    _overrides = await CropStageOverrides.loadForPlot(_plotKey);
    if (!mounted) return;
    setState(() => _effectiveStages = _buildEffectiveStages());
  }

  void _showStageSheet(DateTime date, _EffectiveStage? stage) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) {
        if (stage == null) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TX('🌱', style: TextStyle(fontSize: 28)),
              SizedBox(height: 10),
              TX('No stage data for this date',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ]),
          );
        }
        final dayInStage = date
                .difference(DateTime(stage.startDate!.year,
                    stage.startDate!.month, stage.startDate!.day))
                .inDays +
            1;
        final color = _colorForOrder(stage.order);
        return Padding(
          padding: EdgeInsets.fromLTRB(
              22, 22, 22, 24 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Container(
                      width: 10,
                      height: 10,
                      decoration:
                          BoxDecoration(color: color, shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Expanded(
                      child: TX(stage.name,
                          style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1B1B1B)))),
                  if (stage.isCurrent)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                          color: _green.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(20)),
                      child: const TX('Current',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: _green)),
                    ),
                ]),
                const SizedBox(height: 10),
                Text(
                    '${tr("Day")} $dayInStage ${tr("of")} ${stage.durationDays}',
                    style:
                        TextStyle(fontSize: 13.5, color: Colors.grey.shade700)),
                const SizedBox(height: 2),
                TX('Starts ${stage.displayDate}',
                    style:
                        TextStyle(fontSize: 12.5, color: Colors.grey.shade500)),
                if (stage.note.trim().isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                        color: color.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(12)),
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const TX('📝', style: TextStyle(fontSize: 14)),
                          const SizedBox(width: 8),
                          Expanded(
                              child: Text(stage.note,
                                  style: const TextStyle(
                                      fontSize: 13, color: Color(0xFF1B1B1B)))),
                        ]),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      _openEditSheet(stage);
                    },
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: color),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: Icon(Icons.edit_rounded, size: 18, color: color),
                    label: Text(tr('Edit this stage'),
                        style: TextStyle(
                            color: color, fontWeight: FontWeight.w700)),
                  ),
                ),
              ]),
        );
      },
    );
  }

  // ── Edit a stage: dates, duration and the "what to do" note ─────────────
  void _openEditSheet(_EffectiveStage stage) {
    DateTime? startDate = stage.startDate;
    final durationCtrl = TextEditingController(text: '${stage.durationDays}');
    final noteCtrl = TextEditingController(text: stage.note);
    final color = _colorForOrder(stage.order);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(builder: (sheetCtx, setSheetState) {
          return Padding(
            padding: EdgeInsets.fromLTRB(
                22, 20, 22, 20 + MediaQuery.of(sheetCtx).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                              color: color, shape: BoxShape.circle)),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text('${tr("Edit")} ${stage.name}',
                              style: const TextStyle(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF1B1B1B)))),
                    ]),
                    const SizedBox(height: 4),
                    TX('This plot\'s stage model is a guide — correct it if your field differs.',
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey.shade500)),
                    const SizedBox(height: 18),
                    TX('Start date',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.grey.shade700)),
                    const SizedBox(height: 6),
                    GestureDetector(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: sheetCtx,
                          initialDate: startDate ?? DateTime.now(),
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                        );
                        if (picked != null) {
                          setSheetState(() => startDate = picked);
                        }
                      },
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(children: [
                          Icon(Icons.calendar_today_rounded,
                              size: 16, color: Colors.grey.shade600),
                          const SizedBox(width: 10),
                          Text(
                              startDate != null
                                  ? DateFormat('dd MMM yyyy').format(startDate!)
                                  : tr('Not set'),
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TX('Duration (days)',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.grey.shade700)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: durationCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide:
                                BorderSide(color: Colors.grey.shade300)),
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide:
                                BorderSide(color: Colors.grey.shade300)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TX('What should be done in this stage',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.grey.shade700)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: noteCtrl,
                      maxLines: 3,
                      maxLength: 140,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: tr(
                            'e.g. Apply nitrogen top-dressing, check for shoot borer'),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide:
                                BorderSide(color: Colors.grey.shade300)),
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide:
                                BorderSide(color: Colors.grey.shade300)),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(children: [
                      if (stage.hasOverride)
                        TextButton(
                          onPressed: () async {
                            await CropStageOverrides.clearOverride(
                                _plotKey, stage.order);
                            _overrides =
                                await CropStageOverrides.loadForPlot(_plotKey);
                            if (!mounted) return;
                            setState(() =>
                                _effectiveStages = _buildEffectiveStages());
                            if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                          },
                          child: Text(tr('Reset to default'),
                              style: const TextStyle(color: Colors.grey)),
                        ),
                      const Spacer(),
                      SizedBox(
                        width: 140,
                        child: ElevatedButton(
                          onPressed: () async {
                            final duration =
                                int.tryParse(durationCtrl.text.trim()) ??
                                    stage.durationDays;
                            await _saveOverride(stage,
                                startDate: startDate,
                                durationDays: duration,
                                note: noteCtrl.text.trim());
                            if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _green,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                          ),
                          child: Text(tr('Save'),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      ),
                    ]),
                  ]),
            ),
          );
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final isCurrentMonth =
        _visibleMonth.year == now.year && _visibleMonth.month == now.month;

    return Scaffold(
      backgroundColor: const Color(0xFFF6F8F4),
      body: SafeArea(
          child: Column(children: [
        _buildHeader(),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
            child: Column(children: [
              _buildModeToggle(),
              const SizedBox(height: 14),
              _buildMonthNav(isCurrentMonth),
              const SizedBox(height: 14),
              _buildCalendarCard(now),
              const SizedBox(height: 16),
              if (_mode == _CalendarMode.normal) ...[
                _buildSummaryCard(),
                const SizedBox(height: 14),
                _buildExportButton(),
              ] else
                _buildStagesSummary(),
            ]),
          ),
        ),
      ])),
    );
  }

  // ── Header ───────────────────────────────────────────────────────────────
  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 20, 22),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF1B5E20), Color(0xFF2E7D32), Color(0xFF43A047)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Row(children: [
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
        ),
        const Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TX('Farm Diary',
              style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: -0.3)),
          SizedBox(height: 2),
          TX('Tap a date to see what happened on your farm',
              style: TextStyle(fontSize: 13, color: Colors.white70)),
        ])),
      ]),
    );
  }

  // ── Normal / Stages toggle ──────────────────────────────────────────────
  Widget _buildModeToggle() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 10,
              offset: const Offset(0, 3))
        ],
      ),
      child: Row(children: [
        Expanded(
            child: _toggleSegment(
                'Normal', Icons.event_note_rounded, _CalendarMode.normal)),
        Expanded(
            child: _toggleSegment(
                'Stages', Icons.eco_rounded, _CalendarMode.stages)),
      ]),
    );
  }

  Widget _toggleSegment(String label, IconData icon, _CalendarMode mode) {
    final selected = _mode == mode;
    return GestureDetector(
      onTap: () => _setMode(mode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? _green : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon,
              size: 16, color: selected ? Colors.white : Colors.grey.shade500),
          const SizedBox(width: 6),
          TX(label,
              style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: selected ? Colors.white : Colors.grey.shade500)),
        ]),
      ),
    );
  }

  // ── Month navigator ──────────────────────────────────────────────────────
  Widget _buildMonthNav(bool isCurrentMonth) {
    return Row(children: [
      _navArrow(Icons.chevron_left_rounded, () => _changeMonth(-1)),
      Expanded(
        child: Column(children: [
          TX(_months[_visibleMonth.month - 1],
              style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1B1B1B))),
          TX('${_visibleMonth.year}',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade500)),
        ]),
      ),
      _navArrow(Icons.chevron_right_rounded, () => _changeMonth(1)),
    ]);
  }

  Widget _navArrow(IconData icon, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.05),
                  blurRadius: 8,
                  offset: const Offset(0, 2))
            ],
          ),
          child: Icon(icon, color: _green, size: 24),
        ),
      );

  // ── Calendar grid ─────────────────────────────────────────────────────────
  Widget _buildCalendarCard(DateTime now) {
    final firstOfMonth = DateTime(_visibleMonth.year, _visibleMonth.month, 1);
    final daysInMonth =
        DateTime(_visibleMonth.year, _visibleMonth.month + 1, 0).day;
    // Sunday-first grid to match the S M T W T F S header.
    final leadingBlanks = firstOfMonth.weekday % 7;
    final totalCells = leadingBlanks + daysInMonth;
    final trailingBlanks = (7 - (totalCells % 7)) % 7;

    final showStages = _mode == _CalendarMode.stages;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 16,
              offset: const Offset(0, 6))
        ],
      ),
      child: Column(children: [
        Row(children: [
          for (final l in _weekdayLetters)
            Expanded(
                child: Center(
                    child: TX(l,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Colors.grey.shade400)))),
        ]),
        const SizedBox(height: 8),
        if (showStages && !_plotIsGrapes)
          _buildNoCropState()
        else if (showStages && _stagesLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
                child:
                    CircularProgressIndicator(color: _green, strokeWidth: 2.4)),
          )
        else if (showStages && _stagesError != null)
          _buildStagesError()
        else if (_loading && !showStages)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
                child:
                    CircularProgressIndicator(color: _green, strokeWidth: 2.4)),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7, childAspectRatio: showStages ? 0.68 : 0.92),
            itemCount: leadingBlanks + daysInMonth + trailingBlanks,
            itemBuilder: (_, i) {
              if (i < leadingBlanks || i >= leadingBlanks + daysInMonth) {
                return const SizedBox.shrink();
              }
              final dayNum = i - leadingBlanks + 1;
              final date =
                  DateTime(_visibleMonth.year, _visibleMonth.month, dayNum);
              final isToday = date.year == now.year &&
                  date.month == now.month &&
                  date.day == now.day;
              final isFuture =
                  date.isAfter(DateTime(now.year, now.month, now.day));
              if (showStages) {
                final stage = _stageForDate(date);
                return _buildStageDayCell(dayNum, date, isToday, stage);
              }
              final cats = _dayCategories[dayNum] ?? const <DiaryCategory>{};
              return _buildDayCell(dayNum, date, isToday, isFuture, cats);
            },
          ),
      ]),
    );
  }

  Widget _buildNoCropState() {
    final crop = widget.field?.crop.trim() ?? '';
    final hasAnyCrop = crop.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 12),
      child: Column(children: [
        const TX('🍇', style: TextStyle(fontSize: 30)),
        const SizedBox(height: 10),
        TX(
          hasAnyCrop
              ? 'Growth stages are available for Grapes plots only'
              : 'No crop registered for this plot yet',
          textAlign: TextAlign.center,
          style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF1B1B1B)),
        ),
        const SizedBox(height: 4),
        Text(
          hasAnyCrop
              ? "This plot is registered as $crop, so there's no stage calendar for it here."
              : 'Register this plot as a Grapes plot to see its growth-stage calendar here.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
        ),
      ]),
    );
  }

  Widget _buildStagesError() {
    if (_stagesErrorIsNotGrapes) {
      // Server-confirmed "not a Grapes plot" -- show its own message
      // verbatim and skip Retry, since retrying won't change the answer.
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 16),
        child: Column(children: [
          const TX('🍇', style: TextStyle(fontSize: 28)),
          const SizedBox(height: 10),
          const TX('Growth stages are available for Grapes plots only',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1B1B1B))),
          const SizedBox(height: 4),
          Text(_stagesError ?? '',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
        ]),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 12),
      child: Column(children: [
        const Icon(Icons.cloud_off_rounded, color: Colors.grey, size: 28),
        const SizedBox(height: 10),
        const TX('Could not load the growth stages',
            style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: Color(0xFF1B1B1B))),
        const SizedBox(height: 4),
        // Show the actual error instead of a generic line -- this is the
        // one piece of information that tells us (or support) whether this
        // is a real network issue, a server error, or a bad request, so
        // don't hide it behind boilerplate.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            _stagesError?.isNotEmpty == true
                ? _stagesError!
                : 'Check your connection and try again.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
        ),
        if (_lastRequestDebug != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            margin: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(
              _lastRequestDebug!,
              textAlign: TextAlign.left,
              style: TextStyle(
                  fontSize: 10.5,
                  color: Colors.grey.shade600,
                  fontFamily: 'monospace'),
            ),
          ),
        ],
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: () => _loadStages(forceRefresh: true),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: _green),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const TX('Retry',
              style: TextStyle(color: _green, fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }

  Widget _buildDayCell(int dayNum, DateTime date, bool isToday, bool isFuture,
      Set<DiaryCategory> cats) {
    final dots = cats.take(3).toList();
    return GestureDetector(
      onTap: () => _openDay(date),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isToday ? _green : Colors.transparent,
              border: isToday
                  ? null
                  : (cats.isNotEmpty || isFuture
                      ? Border.all(color: _green.withOpacity(0.18))
                      : null),
            ),
            child: TX('$dayNum',
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
                    color: isToday ? Colors.white : const Color(0xFF1B1B1B))),
          ),
          const SizedBox(height: 3),
          SizedBox(
            height: 5,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final c in dots)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                          color: c.color, shape: BoxShape.circle)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _buildStageDayCell(
      int dayNum, DateTime date, bool isToday, _EffectiveStage? stage) {
    final color = stage != null ? _colorForOrder(stage.order) : null;
    return GestureDetector(
      onTap: () => _showStageSheet(date, stage),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isToday
                  ? _green
                  : (color != null
                      ? color.withOpacity(stage!.isCurrent ? 0.28 : 0.14)
                      : Colors.transparent),
              border: isToday
                  ? null
                  : (stage?.isCurrent == true
                      ? Border.all(color: color!, width: 1.6)
                      : (color != null
                          ? Border.all(color: color.withOpacity(0.35))
                          : null)),
            ),
            child: Text('$dayNum',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: isToday || stage?.isCurrent == true
                        ? FontWeight.w800
                        : FontWeight.w600,
                    color: isToday ? Colors.white : const Color(0xFF1B1B1B))),
          ),
          const SizedBox(height: 2),
          if (stage != null)
            SizedBox(
              width: 44,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(stage.shortLabel,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 8.2,
                        fontWeight: FontWeight.w700,
                        color: color)),
                if (stage.note.trim().isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: TX('📝', style: TextStyle(fontSize: 7)),
                  ),
              ]),
            )
          else
            const SizedBox(height: 11),
        ]),
      ),
    );
  }

  // ── Month summary card (Normal mode) ────────────────────────────────────
  Widget _buildSummaryCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFE8F5E9),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(14)),
          alignment: Alignment.center,
          child: const TX('📔', style: TextStyle(fontSize: 22)),
        ),
        const SizedBox(width: 14),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              '$_monthEntryCount ${_monthEntryCount == 1 ? "entry" : "entries"}${tr(' this month')}',
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1B1B1B))),
          const SizedBox(height: 2),
          TX('Actions, recommendations, spraying, irrigation & more',
              style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600)),
        ])),
      ]),
    );
  }

  // ── Stage progress + legend (Stages mode) ───────────────────────────────
  Widget _buildStagesSummary() {
    final result = _stagesResult;
    if (!_plotIsGrapes || result == null) return const SizedBox.shrink();

    // These two states take priority over a stage-progress card, exactly
    // mirroring the web app's own display rule (CropStageValue.tsx):
    // seasonOver first, then notStarted, then the actual current stage.
    if (result.seasonOver) {
      return _buildSimpleStatusCard(
          '🍇', 'Season ended', "This vineyard's season has ended.");
    }
    if (result.notStarted) {
      return _buildSimpleStatusCard(
          '🌱', 'Not started', "This vineyard's season hasn't started yet.");
    }
    if (_effectiveStages.isEmpty || result.currentStage == null) {
      return _buildSimpleStatusCard('🍇', 'No stage data',
          "The server didn't return stage details for this plot yet.");
    }

    final field = widget.field!;
    final current = _effectiveStages.firstWhere((s) => s.isCurrent,
        orElse: () => _effectiveStages.first);
    final now = DateTime.now();
    final stageDayIdx = current.startDate != null
        ? now
                .difference(DateTime(current.startDate!.year,
                    current.startDate!.month, current.startDate!.day))
                .inDays +
            1
        : result.currentStage!.stageDay;
    final stageFrac = current.durationDays > 0
        ? (stageDayIdx / current.durationDays).clamp(0.0, 1.0)
        : 0.0;
    final hasSeasonTotals = result.seasonDay != null &&
        result.seasonLengthDays != null &&
        result.seasonLengthDays! > 0;
    final seasonFrac = hasSeasonTotals
        ? (result.seasonDay! / result.seasonLengthDays!).clamp(0.0, 1.0)
        : 0.0;
    final currentColor = _colorForOrder(current.order);
    // "S8 of 12" -- only shown when the full stage list came through;
    // the API doesn't guarantee it (text-card-only responses omit it).
    final stageCountLabel = result.totalStages > 0
        ? '${tr("Stage")} ${current.order} ${tr("of")} ${result.totalStages}'
        : null;
    final subtitleParts = [
      if (field.crop.trim().isNotEmpty) field.crop.trim(),
      if (field.cropVariety != null && field.cropVariety!.trim().isNotEmpty)
        field.cropVariety!.trim(),
      if (stageCountLabel != null) stageCountLabel,
    ];

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // Current stage progress card
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: currentColor.withOpacity(0.08),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                  color: Colors.white, borderRadius: BorderRadius.circular(13)),
              alignment: Alignment.center,
              child: const TX('🌱', style: TextStyle(fontSize: 20)),
            ),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  TX(current.name.isNotEmpty ? current.name : 'Current stage',
                      style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1B1B1B))),
                  if (subtitleParts.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(subtitleParts.join(' · '),
                        style: TextStyle(
                            fontSize: 12.5, color: Colors.grey.shade600)),
                  ],
                ])),
            IconButton(
              onPressed: () => _openEditSheet(current),
              icon: Icon(Icons.edit_rounded, size: 19, color: currentColor),
              tooltip: tr('Edit this stage'),
            ),
          ]),
          if (current.note.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: Colors.white, borderRadius: BorderRadius.circular(10)),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const TX('📝', style: TextStyle(fontSize: 13)),
                const SizedBox(width: 6),
                Expanded(
                    child: Text(current.note,
                        style: const TextStyle(
                            fontSize: 12.5, color: Color(0xFF1B1B1B)))),
              ]),
            ),
          ],
          const SizedBox(height: 14),
          _progressRow('Stage progress', '$stageDayIdx/${current.durationDays}',
              stageFrac, currentColor),
          if (hasSeasonTotals) ...[
            const SizedBox(height: 12),
            _progressRow(
              'Season progress',
              result.seasonDaysLabel.isNotEmpty
                  ? result.seasonDaysLabel
                  : '${result.seasonDay}/${result.seasonLengthDays}',
              seasonFrac,
              _green,
            ),
          ],
        ]),
      ),
      // All-stages legend -- only when the server actually gave us more
      // than just the single current stage (not guaranteed by this API).
      if (_effectiveStages.length > 1) ...[
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 10),
          child: Row(children: [
            const Expanded(
                child: TX('All stages',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1B1B1B)))),
            TX('Tap a stage to edit',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
          ]),
        ),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.04),
                  blurRadius: 14,
                  offset: const Offset(0, 5))
            ],
          ),
          child: Column(
            children: [
              for (int i = 0; i < _effectiveStages.length; i++) ...[
                _buildStageRow(_effectiveStages[i]),
                if (i != _effectiveStages.length - 1)
                  Divider(height: 1, indent: 54, color: Colors.grey.shade100),
              ],
            ],
          ),
        ),
      ],
    ]);
  }

  Widget _buildSimpleStatusCard(String emoji, String title, String subtitle) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
          color: _green.withOpacity(0.06),
          borderRadius: BorderRadius.circular(20)),
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(13)),
          alignment: Alignment.center,
          child: Text(emoji, style: const TextStyle(fontSize: 20)),
        ),
        const SizedBox(width: 12),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TX(title,
              style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1B1B1B))),
          const SizedBox(height: 2),
          TX(subtitle,
              style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600)),
        ])),
      ]),
    );
  }

  Widget _progressRow(
      String label, String fractionLabel, double frac, Color color) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        TX(label,
            style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: Colors.grey.shade700)),
        Text(fractionLabel.isNotEmpty ? '$fractionLabel ${tr("days")}' : '',
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w700, color: color)),
      ]),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: LinearProgressIndicator(
          value: frac,
          minHeight: 7,
          backgroundColor: color.withOpacity(0.12),
          valueColor: AlwaysStoppedAnimation(color),
        ),
      ),
    ]);
  }

  Widget _buildStageRow(_EffectiveStage stage) {
    final color = _colorForOrder(stage.order);
    return InkWell(
      onTap: () => _openEditSheet(stage),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: stage.isCurrent ? color : color.withOpacity(0.12),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text('${stage.order}',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: stage.isCurrent ? Colors.white : color)),
          ),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Row(children: [
                  Flexible(
                      child: TX(stage.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: stage.isCurrent
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: const Color(0xFF1B1B1B)))),
                  if (stage.hasOverride) ...[
                    const SizedBox(width: 6),
                    Icon(Icons.push_pin_rounded,
                        size: 12, color: Colors.grey.shade400),
                  ],
                ]),
                const SizedBox(height: 1),
                Text(
                    '${tr("From")} ${stage.displayDate} · ${stage.durationDays} ${tr("days")}',
                    style:
                        TextStyle(fontSize: 11.5, color: Colors.grey.shade500)),
                if (stage.note.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text('📝 ${stage.note}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11, color: Colors.grey.shade600)),
                  ),
              ])),
          if (stage.isCurrent)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                  color: color.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20)),
              child: TX('Now',
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: color)),
            ),
          const SizedBox(width: 4),
          Icon(Icons.edit_rounded, size: 16, color: Colors.grey.shade300),
        ]),
      ),
    );
  }

  // ── Export month PDF ──────────────────────────────────────────────────────
  Widget _buildExportButton() {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: _exporting ? null : _exportMonth,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 14),
          side: BorderSide(color: _green.withOpacity(0.4)),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        icon: _exporting
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: _green))
            : const Icon(Icons.picture_as_pdf_rounded, color: _green, size: 20),
        label: TX(_exporting ? 'Preparing PDF…' : 'Download this month as PDF',
            style: const TextStyle(
                fontSize: 15, fontWeight: FontWeight.w700, color: _green)),
      ),
    );
  }
}
