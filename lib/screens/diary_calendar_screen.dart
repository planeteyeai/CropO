import 'package:flutter/material.dart';
import '../constants/app_constants.dart';
import '../services/diary_service.dart';
import '../services/diary_pdf_service.dart';
import 'day_diary_screen.dart';

import '../widgets/tx.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  DIARY CALENDAR — the Profile entry point for the farmer's personal diary.
//  A clean month calendar; days with recorded activity show small colored
//  dots (one per category, capped at 3). Tapping a date opens that day's
//  diary. Live market prices and alert notifications never appear here —
//  they're recorded elsewhere in the app.
// ═══════════════════════════════════════════════════════════════════════════

class DiaryCalendarScreen extends StatefulWidget {
  const DiaryCalendarScreen({super.key});

  @override
  State<DiaryCalendarScreen> createState() => _DiaryCalendarScreenState();
}

class _DiaryCalendarScreenState extends State<DiaryCalendarScreen> {
  static const _green = AppColors.primary;
  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July',
    'August', 'September', 'October', 'November', 'December',
  ];
  static const _weekdayLetters = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];

  DateTime _visibleMonth = DateTime(DateTime.now().year, DateTime.now().month);
  Map<int, Set<DiaryCategory>> _dayCategories = {};
  int _monthEntryCount = 0;
  bool _loading = true;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _loadMonth();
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
    setState(() => _visibleMonth = DateTime(_visibleMonth.year, _visibleMonth.month + delta));
    _loadMonth();
  }

  Future<void> _openDay(DateTime day) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DayDiaryScreen(date: day),
    ));
    _loadMonth(); // reflect any edits made in the day view
  }

  Future<void> _exportMonth() async {
    setState(() => _exporting = true);
    try {
      await DiaryPdfService.export(DiaryReportRange.month, _visibleMonth);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: TX('Could not generate the PDF. Please try again.')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final isCurrentMonth = _visibleMonth.year == now.year && _visibleMonth.month == now.month;

    return Scaffold(
      backgroundColor: const Color(0xFFF6F8F4),
      body: SafeArea(child: Column(children: [
        _buildHeader(),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
            child: Column(children: [
              _buildMonthNav(isCurrentMonth),
              const SizedBox(height: 14),
              _buildCalendarCard(now),
              const SizedBox(height: 16),
              _buildSummaryCard(),
              const SizedBox(height: 14),
              _buildExportButton(),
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
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ),
      ),
      child: Row(children: [
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
        ),
        const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TX('Farm Diary', style: TextStyle(
              fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: -0.3)),
          SizedBox(height: 2),
          TX('Tap a date to see what happened on your farm',
              style: TextStyle(fontSize: 13, color: Colors.white70)),
        ])),
      ]),
    );
  }

  // ── Month navigator ──────────────────────────────────────────────────────
  Widget _buildMonthNav(bool isCurrentMonth) {
    return Row(children: [
      _navArrow(Icons.chevron_left_rounded, () => _changeMonth(-1)),
      Expanded(
        child: Column(children: [
          TX('${_months[_visibleMonth.month - 1]}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFF1B1B1B))),
          TX('${_visibleMonth.year}',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.grey.shade500)),
        ]),
      ),
      _navArrow(Icons.chevron_right_rounded, () => _changeMonth(1)),
    ]);
  }

  Widget _navArrow(IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 40, height: 40,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Icon(icon, color: _green, size: 24),
    ),
  );

  // ── Calendar grid ─────────────────────────────────────────────────────────
  Widget _buildCalendarCard(DateTime now) {
    final firstOfMonth = DateTime(_visibleMonth.year, _visibleMonth.month, 1);
    final daysInMonth = DateTime(_visibleMonth.year, _visibleMonth.month + 1, 0).day;
    // Sunday-first grid to match the S M T W T F S header.
    final leadingBlanks = firstOfMonth.weekday % 7;
    final totalCells = leadingBlanks + daysInMonth;
    final trailingBlanks = (7 - (totalCells % 7)) % 7;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 16, offset: const Offset(0, 6))],
      ),
      child: Column(children: [
        Row(children: [
          for (final l in _weekdayLetters)
            Expanded(child: Center(child: TX(l,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.grey.shade400)))),
        ]),
        const SizedBox(height: 8),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: CircularProgressIndicator(color: _green, strokeWidth: 2.4)),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7, childAspectRatio: 0.92),
            itemCount: leadingBlanks + daysInMonth + trailingBlanks,
            itemBuilder: (_, i) {
              if (i < leadingBlanks || i >= leadingBlanks + daysInMonth) {
                return const SizedBox.shrink();
              }
              final dayNum = i - leadingBlanks + 1;
              final date = DateTime(_visibleMonth.year, _visibleMonth.month, dayNum);
              final isToday = date.year == now.year && date.month == now.month && date.day == now.day;
              final isFuture = date.isAfter(DateTime(now.year, now.month, now.day));
              final cats = _dayCategories[dayNum] ?? const <DiaryCategory>{};
              return _buildDayCell(dayNum, date, isToday, isFuture, cats);
            },
          ),
      ]),
    );
  }

  Widget _buildDayCell(int dayNum, DateTime date, bool isToday, bool isFuture, Set<DiaryCategory> cats) {
    final dots = cats.take(3).toList();
    return GestureDetector(
      onTap: isFuture ? null : () => _openDay(date),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 34, height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isToday ? _green : Colors.transparent,
              border: isToday ? null : (cats.isNotEmpty
                  ? Border.all(color: _green.withOpacity(0.18))
                  : null),
            ),
            child: TX('$dayNum', style: TextStyle(
                fontSize: 14,
                fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
                color: isFuture
                    ? Colors.grey.shade300
                    : (isToday ? Colors.white : const Color(0xFF1B1B1B)))),
          ),
          const SizedBox(height: 3),
          SizedBox(
            height: 5,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final c in dots)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: Container(width: 4, height: 4,
                      decoration: BoxDecoration(color: c.color, shape: BoxShape.circle)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  // ── Month summary card ────────────────────────────────────────────────────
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
          width: 46, height: 46,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
          alignment: Alignment.center,
          child: const TX('📔', style: TextStyle(fontSize: 22)),
        ),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$_monthEntryCount ${_monthEntryCount == 1 ? "entry" : "entries"}${tr(' this month')}',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF1B1B1B))),
          const SizedBox(height: 2),
          TX('Actions, recommendations, spraying, irrigation & more',
              style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600)),
        ])),
      ]),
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        icon: _exporting
            ? const SizedBox(width: 16, height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: _green))
            : const Icon(Icons.picture_as_pdf_rounded, color: _green, size: 20),
        label: TX(_exporting ? 'Preparing PDF…' : 'Download this month as PDF',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: _green)),
      ),
    );
  }
}
