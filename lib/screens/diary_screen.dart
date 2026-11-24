import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import '../services/diary_service.dart';

import '../widgets/tx.dart';
import '../utils/mixpanel_events.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  PERSONAL DIARY — full-screen, chronological log of everything the app
//  has automatically recorded for this farmer: sensor readings, path
//  recordings, language changes, applied recommendations, completed
//  routine tasks, crop stage transitions, market price snapshots.
//  Opened from Profile.
// ═══════════════════════════════════════════════════════════════════════════

class DiaryScreen extends StatefulWidget {
  const DiaryScreen({super.key});

  @override
  State<DiaryScreen> createState() => _DiaryScreenState();
}

class _DiaryScreenState extends State<DiaryScreen> {
  static const _green = Color(0xFF2E7D32);

  List<DiaryEntry> _entries = [];
  bool _loading = true;
  DiaryCategory? _filter;

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Farm Diary');
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final entries = await DiaryService.getEntries(filter: _filter);
    if (mounted) setState(() { _entries = entries; _loading = false; });
  }

  void _setFilter(DiaryCategory? cat) {
    setState(() => _filter = cat);
    _load();
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const TX('Clear Diary', style: TextStyle(fontWeight: FontWeight.w900)),
        content: const TX('This permanently deletes every recorded entry. This can\'t be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const TX('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const TX('Clear everything')),
        ],
      ),
    );
    if (ok == true) {
      await DiaryService.clearAll();
      _load();
    }
  }

  String _dayLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final that = DateTime(d.year, d.month, d.day);
    final diff = today.difference(that).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    const days = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
    return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]} ${d.year}';
  }

  Map<String, List<DiaryEntry>> _groupByDay(List<DiaryEntry> entries) {
    final grouped = <String, List<DiaryEntry>>{};
    for (final e in entries) {
      final key = _dayLabel(e.timestamp);
      grouped.putIfAbsent(key, () => []).add(e);
    }
    return grouped;
  }

  @override
  Widget build(BuildContext context) {
    final grouped = _groupByDay(_entries);
    final dayKeys = grouped.keys.toList(); // already newest-first since _entries is newest-first

    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),
      body: SafeArea(child: Column(children: [
        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 20),
          decoration: const BoxDecoration(
            gradient: LinearGradient(colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)],
                begin: Alignment.topLeft, end: Alignment.bottomRight),
          ),
          child: Row(children: [
            GestureDetector(onTap: () => Navigator.of(context).pop(),
                child: const Icon(Icons.arrow_back_rounded, color: Colors.white)),
            const SizedBox(width: 12),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TX('Personal Diary', style: TextStyle(
                  fontSize: 18, fontWeight: FontWeight.w900, color: Colors.white)),
              TX('Everything the app has recorded, automatically',
                  style: TextStyle(fontSize: 14, color: Colors.white70)),
            ])),
            IconButton(onPressed: _confirmClear,
                icon: const Icon(Icons.delete_outline_rounded, color: Colors.white)),
          ]),
        ),

        // Category filter chips
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            children: [
              _filterChip(null, 'All'),
              _filterChip(DiaryCategory.soilNpk, 'Soil NPK'),
              _filterChip(DiaryCategory.soilMoisture, 'Soil Moisture'),
              _filterChip(DiaryCategory.waterUptake, 'Water Uptake'),
              _filterChip(DiaryCategory.waterBalance, 'Irrigation'),
              _filterChip(DiaryCategory.pathRecorded, 'Paths'),
              _filterChip(DiaryCategory.cropStage, 'Crop Stage'),
              _filterChip(DiaryCategory.recommendation, 'Recommendations'),
              _filterChip(DiaryCategory.routine, 'Routine'),
              _filterChip(DiaryCategory.marketPrice, 'Market'),
              _filterChip(DiaryCategory.plot, 'Plots'),
              _filterChip(DiaryCategory.alert, 'Alerts'),
              _filterChip(DiaryCategory.scan, 'Scans'),
              _filterChip(DiaryCategory.booking, 'Bookings'),
              _filterChip(DiaryCategory.chat, 'CropO'),
              _filterChip(DiaryCategory.layer, 'Map Layers'),
              _filterChip(DiaryCategory.streak, 'Streaks'),
              _filterChip(DiaryCategory.weather, 'Weather'),
              _filterChip(DiaryCategory.language, 'Settings'),
              _filterChip(DiaryCategory.account, 'Account'),
            ],
          ),
        ),

        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: _green))
              : _entries.isEmpty
                  ? Center(child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.menu_book_rounded, size: 48, color: Colors.grey.shade300),
                        const SizedBox(height: 12),
                        TX('Nothing recorded yet',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.grey.shade500)),
                        const SizedBox(height: 4),
                        TX('As you use the app — check soil data, record a path, apply a\n'
                            'recommendation — it\'ll show up here automatically.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 14, color: Colors.grey.shade400, height: 1.5)),
                      ]),
                    ))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      itemCount: dayKeys.length,
                      itemBuilder: (_, i) {
                        final day = dayKeys[i];
                        final dayEntries = grouped[day]!;
                        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                            child: TX(day, style: const TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w900,
                                color: _green, letterSpacing: 0.5)),
                          ),
                          ...dayEntries.map(_entryTile),
                        ]);
                      },
                    ),
        ),
      ])),
    );
  }

  Widget _filterChip(DiaryCategory? cat, String label) {
    final selected = _filter == cat;
    final color = cat?.color ?? _green;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () => _setFilter(cat),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? color : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: selected ? color : Colors.grey.shade300),
          ),
          child: TX(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
              color: selected ? Colors.white : Colors.grey.shade600)),
        ),
      ),
    );
  }

  Widget _entryTile(DiaryEntry e) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.03), blurRadius: 8)],
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: 34, height: 34,
          decoration: BoxDecoration(color: e.category.color.withOpacity(0.10), shape: BoxShape.circle),
          alignment: Alignment.center,
          child: TX(e.category.emoji, style: const TextStyle(fontSize: 16))),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: TX(e.title, style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E)))),
            TX(e.formattedTime, style: TextStyle(fontSize: 13, color: Colors.grey.shade400)),
          ]),
          if (e.detail.isNotEmpty) ...[
            const SizedBox(height: 3),
            TX(e.detail, style: TextStyle(fontSize: 14, color: Colors.grey.shade600, height: 1.4)),
          ],
        ])),
      ]),
    );
  }
}
