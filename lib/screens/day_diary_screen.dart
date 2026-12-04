import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import '../constants/app_constants.dart';
import '../services/diary_service.dart';
import '../services/diary_pdf_service.dart';

import '../widgets/tx.dart';
import '../utils/mixpanel_events.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  DAY DIARY — everything recorded for one date: pesticide/fertilizer
//  applications, spraying, irrigation, recommendations followed, sensor
//  snapshots and more. Live market prices and alert notifications are
//  excluded (recorded elsewhere). Every entry is editable; farmers can also
//  add their own entries with a numeric value + unit. Day/Week PDF export
//  lives here; Month export lives on the calendar screen.
// ═══════════════════════════════════════════════════════════════════════════

class DayDiaryScreen extends StatefulWidget {
  final DateTime date;
  final String? plot;
  final String? highlightEntryId;
  const DayDiaryScreen({
    super.key,
    required this.date,
    this.plot,
    this.highlightEntryId,
  });

  @override
  State<DayDiaryScreen> createState() => _DayDiaryScreenState();
}

class _DayDiaryScreenState extends State<DayDiaryScreen> {
  static const _green = AppColors.primary;
  static const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  List<DiaryEntry> _entries = [];
  bool _loading = true;
  bool _exporting = false;
  bool _saving = false;
  final _highlightKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Day Diary');
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final entries = await DiaryService.getEntriesForDay(widget.date);
    if (!mounted) return;
    setState(() { _entries = entries; _loading = false; });
    final highlight = widget.highlightEntryId;
    if (highlight != null && highlight.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _highlightKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx, alignment: 0.2, duration: const Duration(milliseconds: 300));
        }
      });
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  String get _dateLabel {
    final d = widget.date;
    final now = DateTime.now();
    final isToday = d.year == now.year && d.month == now.month && d.day == now.day;
    final base = '${_weekdays[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]} ${d.year}';
    return isToday ? 'Today · $base' : base;
  }

  Future<void> _openEntrySheet({DiaryEntry? existing}) async {
    final result = await showModalBottomSheet<_EntryFormResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EntryFormSheet(date: widget.date, existing: existing),
    );
    if (result == null) return;
    if (_saving) return;
    setState(() => _saving = true);
    try {
      if (result.delete && existing != null) {
        await DiaryService.deleteEntry(existing.id);
      } else if (existing != null) {
        await DiaryService.updateEntry(existing.copyWith(
          timestamp: result.timestamp,
          category: result.category,
          title: result.title,
          detail: result.detail,
          value: result.value,
          clearValue: result.value == null,
          unit: result.unit,
          manual: true,
        ));
      } else {
        await DiaryService.addManualEntry(
          timestamp: result.timestamp,
          category: result.category,
          title: result.title,
          detail: result.detail,
          value: result.value,
          unit: result.unit,
          plot: widget.plot,
        );
      }
      await _load();
    } catch (e) {
      _toast(e.toString().replaceFirst('DiaryApiException: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _confirmDelete(DiaryEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const TX('Delete entry?', style: TextStyle(fontWeight: FontWeight.w800)),
        content: Text('"${e.title}${tr('" will be removed from your diary.')}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const TX('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const TX('Delete')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await DiaryService.deleteEntry(e.id);
        _load();
      } catch (err) {
        _toast(err.toString().replaceFirst('DiaryApiException: ', ''));
      }
    }
  }

  Future<void> _export(DiaryReportRange range) async {
    setState(() => _exporting = true);
    try {
      final saved = await DiaryPdfService.export(range, widget.date);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX('Farm report saved to ${saved.locationLabel}'),
          duration: const Duration(seconds: 4),
        ));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: TX('Could not save the PDF to this phone. Please try again.')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _showExportMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        margin: const EdgeInsets.all(16),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: Row(children: [
              Icon(Icons.picture_as_pdf_rounded, color: _green),
              SizedBox(width: 10),
              TX('Download report', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ]),
          ),
          ListTile(
            leading: const Icon(Icons.today_rounded, color: _green),
            title: const TX('This day'),
            onTap: () { Navigator.pop(context); _export(DiaryReportRange.day); },
          ),
          ListTile(
            leading: const Icon(Icons.view_week_rounded, color: _green),
            title: const TX('This week'),
            onTap: () { Navigator.pop(context); _export(DiaryReportRange.week); },
          ),
          ListTile(
            leading: const Icon(Icons.calendar_month_rounded, color: _green),
            title: const TX('This month'),
            onTap: () { Navigator.pop(context); _export(DiaryReportRange.month); },
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8F4),
      body: SafeArea(child: Column(children: [
        _buildHeader(),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: _green))
              : _entries.isEmpty
                  ? _buildEmpty()
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                      itemCount: _entries.length,
                      itemBuilder: (_, i) {
                        final e = _entries[i];
                        final highlight = widget.highlightEntryId != null &&
                            widget.highlightEntryId == e.id;
                        return KeyedSubtree(
                          key: highlight ? _highlightKey : ValueKey(e.id),
                          child: _buildEntryCard(e, highlight: highlight),
                        );
                      },
                    ),
        ),
      ])),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEntrySheet(),
        backgroundColor: _green,
        icon: const Icon(Icons.add_rounded, color: Colors.white),
        label: const TX('Add entry', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 20),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF1B5E20), Color(0xFF2E7D32), Color(0xFF43A047)],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ),
      ),
      child: Row(children: [
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
        ),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const TX('Day Diary', style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white70, letterSpacing: 1)),
          TX(_dateLabel, style: const TextStyle(
              fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white)),
        ])),
        IconButton(
          tooltip: 'Download farm report',
          onPressed: _exporting ? null : _showExportMenu,
          icon: _exporting
              ? const SizedBox(width: 20, height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.download_rounded, color: Colors.white),
        ),
      ]),
    );
  }

  Widget _buildEmpty() => Center(child: Padding(
    padding: const EdgeInsets.all(32),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      TX('🌱', style: TextStyle(fontSize: 44, color: Colors.grey.shade300)),
      const SizedBox(height: 12),
      const TX('Nothing recorded for this day',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF6B7280))),
      const SizedBox(height: 6),
      TX('Tap "Add entry" to log spraying, fertilizer, irrigation, or\nanything else you did on the farm.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, color: Colors.grey.shade400, height: 1.5)),
    ]),
  ));

  Widget _buildEntryCard(DiaryEntry e, {bool highlight = false}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: highlight ? Border.all(color: _green, width: 2) : null,
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.03), blurRadius: 10, offset: const Offset(0, 3))],
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 40, height: 40,
          decoration: BoxDecoration(color: e.category.color.withOpacity(0.12), shape: BoxShape.circle),
          alignment: Alignment.center,
          child: TX(e.category.emoji, style: const TextStyle(fontSize: 18)),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: TX(e.title, style: const TextStyle(
                fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF1B1B1B)))),
            TX(e.formattedTime, style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400)),
          ]),
          const SizedBox(height: 2),
          TX(e.category.label, style: TextStyle(
              fontSize: 11.5, fontWeight: FontWeight.w700, color: e.category.color)),
          if (e.detail.isNotEmpty) ...[
            const SizedBox(height: 6),
            TX(e.detail, style: TextStyle(fontSize: 13.5, color: Colors.grey.shade600, height: 1.4)),
          ],
          if (e.valueLabel.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: e.category.color.withOpacity(0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: TX(e.valueLabel, style: TextStyle(
                  fontSize: 12.5, fontWeight: FontWeight.w800, color: e.category.color)),
            ),
          ],
          if (e.showsPlannedReminder) ...[
            const SizedBox(height: 8),
            Row(children: [
              Icon(Icons.notifications_active_outlined, size: 14, color: _green.withOpacity(0.85)),
              const SizedBox(width: 6),
              Expanded(child: TX("You'll get a reminder in the app at this time.",
                  style: TextStyle(fontSize: 12, color: _green.withOpacity(0.9)))),
            ]),
          ],
          const SizedBox(height: 10),
          Row(children: [
            _miniAction(Icons.edit_outlined, 'Edit', () => _openEntrySheet(existing: e)),
            const SizedBox(width: 16),
            _miniAction(Icons.delete_outline_rounded, 'Delete', () => _confirmDelete(e), color: Colors.red.shade400),
          ]),
        ])),
      ]),
    );
  }

  Widget _miniAction(IconData icon, String label, VoidCallback onTap, {Color? color}) {
    final c = color ?? Colors.grey.shade500;
    return GestureDetector(
      onTap: onTap,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15, color: c),
        const SizedBox(width: 4),
        TX(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c)),
      ]),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  ADD / EDIT ENTRY SHEET
// ═══════════════════════════════════════════════════════════════════════════

class _EntryFormResult {
  final DateTime timestamp;
  final DiaryCategory category;
  final String title;
  final String detail;
  final num? value;
  final String? unit;
  final bool delete;
  const _EntryFormResult({
    required this.timestamp, required this.category, required this.title,
    required this.detail, this.value, this.unit, this.delete = false,
  });
}

class _EntryFormSheet extends StatefulWidget {
  final DateTime date;
  final DiaryEntry? existing;
  const _EntryFormSheet({required this.date, this.existing});

  @override
  State<_EntryFormSheet> createState() => _EntryFormSheetState();
}

class _EntryFormSheetState extends State<_EntryFormSheet> {
  static const _green = AppColors.primary;

  late DiaryCategory _category;
  late TextEditingController _titleCtrl;
  late TextEditingController _detailCtrl;
  late TextEditingController _valueCtrl;
  late TextEditingController _unitCtrl;
  late TimeOfDay _time;

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Day Diary');
    final e = widget.existing;
    _category = e?.category ?? DiaryCategory.irrigation;
    _titleCtrl = TextEditingController(text: e?.title ?? '');
    _detailCtrl = TextEditingController(text: e?.detail ?? '');
    _valueCtrl = TextEditingController(text: e?.value != null ? '${e!.value}' : '');
    _unitCtrl = TextEditingController(text: e?.unit ?? _category.defaultUnit);
    _time = TimeOfDay.fromDateTime(e?.timestamp ?? DateTime.now());
  }

  @override
  void dispose() {
    _titleCtrl.dispose(); _detailCtrl.dispose(); _valueCtrl.dispose(); _unitCtrl.dispose();
    super.dispose();
  }

  void _pickCategory(DiaryCategory c) {
    setState(() {
      _category = c;
      if (_unitCtrl.text.isEmpty) _unitCtrl.text = c.defaultUnit;
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null) setState(() => _time = picked);
  }

  void _save() {
    if (_titleCtrl.text.trim().isEmpty) return;
    final ts = DateTime(widget.date.year, widget.date.month, widget.date.day, _time.hour, _time.minute);
    final numValue = num.tryParse(_valueCtrl.text.trim());
    Navigator.pop(context, _EntryFormResult(
      timestamp: ts,
      category: _category,
      title: _titleCtrl.text.trim(),
      detail: _detailCtrl.text.trim(),
      value: numValue,
      unit: _unitCtrl.text.trim().isEmpty ? null : _unitCtrl.text.trim(),
    ));
  }

  void _delete() {
    if (widget.existing == null) return;
    Navigator.pop(context, _EntryFormResult(
      timestamp: widget.existing!.timestamp, category: _category,
      title: widget.existing!.title, detail: widget.existing!.detail, delete: true,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Center(child: Container(width: 40, height: 4,
                    decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(4)))),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(child: TX(isEdit ? 'Edit entry' : 'Add diary entry',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
                  if (isEdit)
                    IconButton(onPressed: _delete, icon: Icon(Icons.delete_outline_rounded, color: Colors.red.shade400)),
                ]),
                const SizedBox(height: 4),
                TX('${widget.date.day}/${widget.date.month}/${widget.date.year}',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade500)),
                const SizedBox(height: 16),

                const TX('Category', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF6B7280))),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final c in DiaryService.manualCategories) _categoryChip(c),
                ]),
                const SizedBox(height: 16),

                _label('What did you do?'),
                TextField(
                  controller: _titleCtrl,
                  decoration: _inputDecoration('e.g. Sprayed pesticide on eastern block'),
                ),
                const SizedBox(height: 14),

                Row(children: [
                  Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _label('Amount'),
                    TextField(
                      controller: _valueCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: _inputDecoration('e.g. 250'),
                    ),
                  ])),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _label('Unit'),
                    TextField(controller: _unitCtrl, decoration: _inputDecoration('ml/acre')),
                  ])),
                ]),
                const SizedBox(height: 14),

                _label('Notes (optional)'),
                TextField(
                  controller: _detailCtrl,
                  maxLines: 3,
                  decoration: _inputDecoration('Any additional detail…'),
                ),
                const SizedBox(height: 14),

                _label('Time'),
                GestureDetector(
                  onTap: _pickTime,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F5F4),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(children: [
                      const Icon(Icons.access_time_rounded, size: 18, color: _green),
                      const SizedBox(width: 10),
                      TX(_time.format(context), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
                if (DateTime(widget.date.year, widget.date.month, widget.date.day, _time.hour, _time.minute)
                    .isAfter(DateTime.now())) ...[
                  const SizedBox(height: 8),
                  Row(children: [
                    Icon(Icons.notifications_active_outlined, size: 15, color: _green.withOpacity(0.8)),
                    const SizedBox(width: 6),
                    Expanded(child: TX("You'll get a reminder in the app at this time.",
                        style: TextStyle(fontSize: 12, color: _green.withOpacity(0.9)))),
                  ]),
                ],
                const SizedBox(height: 22),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _save,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _green, foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: TX(isEdit ? 'Save changes' : 'Add to diary',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: TX(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF6B7280))),
  );

  InputDecoration _inputDecoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 14),
    filled: true,
    fillColor: const Color(0xFFF5F5F4),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
  );

  Widget _categoryChip(DiaryCategory c) {
    final sel = c == _category;
    return GestureDetector(
      onTap: () => _pickCategory(c),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: sel ? c.color : const Color(0xFFF5F5F4),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          TX(c.emoji, style: const TextStyle(fontSize: 14)),
          const SizedBox(width: 6),
          TX(c.label, style: TextStyle(
              fontSize: 13, fontWeight: FontWeight.w700,
              color: sel ? Colors.white : Colors.grey.shade600)),
        ]),
      ),
    );
  }
}
