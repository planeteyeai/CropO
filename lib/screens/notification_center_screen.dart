import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import '../constants/app_constants.dart';
import '../services/notification_center_service.dart';
import '../services/notification_api_service.dart';
import 'day_diary_screen.dart';

import '../widgets/tx.dart';
import '../utils/mixpanel_events.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  NOTIFICATION CENTER SCREEN — opened by tapping the bell icon.
// ═══════════════════════════════════════════════════════════════════════════

class NotificationCenterScreen extends StatefulWidget {
  const NotificationCenterScreen({super.key});

  @override
  State<NotificationCenterScreen> createState() => _NotificationCenterScreenState();
}

class _NotificationCenterScreenState extends State<NotificationCenterScreen> {
  List<AppNotification> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Notification Center');
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final items = await NotificationCenterService.getAll();
    if (!mounted) return;
    setState(() { _items = items; _loading = false; });
    // Mark read once the farmer has actually seen the list.
    if (items.any((n) => !n.read)) {
      await NotificationCenterService.markAllRead();
    }
  }

  Future<void> _openPreferences() async {
    final current = await NotificationApiService.getPreferences();
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => _PreferencesSheet(initial: current),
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
              ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
              : _items.isEmpty
                  ? _buildEmpty()
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        itemCount: _items.length,
                        itemBuilder: (_, i) => _buildTile(_items[i]),
                      ),
                    ),
        ),
      ])),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 18),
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
        const Expanded(child: TX('Notifications', style: TextStyle(
            fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white))),
        IconButton(
          onPressed: _openPreferences,
          icon: const Icon(Icons.tune_rounded, color: Colors.white),
          tooltip: tr('Morning / night reminders'),
        ),
      ]),
    );
  }

  Widget _buildEmpty() => Center(child: Padding(
    padding: const EdgeInsets.all(32),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      TX('🔔', style: TextStyle(fontSize: 44, color: Colors.grey.shade300)),
      const SizedBox(height: 12),
      const TX("You're all caught up", style: TextStyle(
          fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF6B7280))),
      const SizedBox(height: 6),
      TX('Rain, weather changes, and farm-status alerts will show up here.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, color: Colors.grey.shade400, height: 1.5)),
    ]),
  ));

  void _openDiary(AppNotification n) {
    final parsed = DateTime.tryParse(n.diaryDate ?? '');
    final now = DateTime.now();
    final date = parsed != null
        ? DateTime(parsed.year, parsed.month, parsed.day)
        : DateTime(now.year, now.month, now.day);
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DayDiaryScreen(
        date: date,
        highlightEntryId: n.diaryEntryId,
      ),
    ));
  }

  Widget _buildTile(AppNotification n) {
    return GestureDetector(
      onTap: n.opensDiary ? () => _openDiary(n) : null,
      child: Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.03), blurRadius: 10, offset: const Offset(0, 3))],
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 38, height: 38,
          decoration: BoxDecoration(color: _tint(n.type).withOpacity(0.12), shape: BoxShape.circle),
          alignment: Alignment.center,
          child: TX(n.type.emoji, style: const TextStyle(fontSize: 17)),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: TX(n.title, style: const TextStyle(
                fontSize: 14.5, fontWeight: FontWeight.w800, color: Color(0xFF1B1B1B)))),
            TX(n.timeAgo, style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
          ]),
          const SizedBox(height: 4),
          TX(n.body, style: TextStyle(fontSize: 13.5, color: Colors.grey.shade600, height: 1.4)),
        ])),
      ]),
    ),
    );
  }

  Color _tint(AppNotificationType t) {
    switch (t) {
      case AppNotificationType.bookingAccepted:   return const Color(0xFF2E7D32);
      case AppNotificationType.bookingRejected:   return const Color(0xFFD32F2F);
      case AppNotificationType.quotationReceived: return const Color(0xFFEF6C00);
      case AppNotificationType.weatherAlert:      return const Color(0xFF0277BD);
      case AppNotificationType.subsidyNews:       return const Color(0xFF6A1B9A);
      case AppNotificationType.youtubeVideo:      return const Color(0xFFC62828);
      case AppNotificationType.dailyMorning:      return const Color(0xFFF9A825);
      case AppNotificationType.dailyNight:        return const Color(0xFF3949AB);
      case AppNotificationType.diary:             return const Color(0xFF2E7D32);
      case AppNotificationType.other:             return const Color(0xFF616161);
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  Morning / night reminder toggle — GET/PATCH
//  /api/notifications/preferences/. If the backend call fails (e.g. not
//  reachable while testing), falls back to both switches on and simply
//  won't persist a change until the backend is reachable — never crashes
//  the sheet.
// ═══════════════════════════════════════════════════════════════════════════
class _PreferencesSheet extends StatefulWidget {
  final NotificationPrefs? initial;
  const _PreferencesSheet({this.initial});

  @override
  State<_PreferencesSheet> createState() => _PreferencesSheetState();
}

class _PreferencesSheetState extends State<_PreferencesSheet> {
  late bool _morning = widget.initial?.morningEnabled ?? true;
  late bool _night = widget.initial?.nightEnabled ?? true;
  bool _saving = false;

  Future<void> _update({bool? morning, bool? night}) async {
    setState(() {
      _saving = true;
      if (morning != null) _morning = morning;
      if (night != null) _night = night;
    });
    await NotificationApiService.updatePreferences(
      morningEnabled: morning,
      nightEnabled: night,
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 40, height: 4,
            decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 18),
          const Align(
            alignment: Alignment.centerLeft,
            child: TX('Daily Reminders', style: TextStyle(
                fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFF1B1B1B))),
          ),
          const SizedBox(height: 4),
          const Align(
            alignment: Alignment.centerLeft,
            child: TX('Choose when CropO checks in with you.', style: TextStyle(
                fontSize: 13, color: Color(0xFF6B7280))),
          ),
          const SizedBox(height: 16),
          _row('☀️', 'Morning', 'Good morning — your farm is ready for today\'s care.',
              _morning, (v) => _update(morning: v)),
          const Divider(height: 24),
          _row('🌙', 'Evening', 'End your day with a quick visit to your farm.',
              _night, (v) => _update(night: v)),
          if (_saving) const Padding(
            padding: EdgeInsets.only(top: 12),
            child: SizedBox(
                width: 18, height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary)),
          ),
        ]),
      ),
    );
  }

  Widget _row(String emoji, String label, String desc, bool value,
      ValueChanged<bool> onChanged) {
    return Row(children: [
      TX(emoji, style: const TextStyle(fontSize: 22)),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TX(label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
        TX(desc, style: TextStyle(fontSize: 12.5, color: Colors.grey.shade500)),
      ])),
      Switch(value: value, onChanged: onChanged, activeColor: AppColors.primary),
    ]);
  }
}