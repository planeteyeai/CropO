import 'package:flutter/material.dart';
import '../constants/app_constants.dart';
import '../services/notification_center_service.dart';
import '../services/analytics_service.dart';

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
    AnalyticsService.instance.logScreen('notification_center');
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
      padding: const EdgeInsets.fromLTRB(8, 8, 20, 18),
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
        const Expanded(child: Text('Notifications', style: TextStyle(
            fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white))),
      ]),
    );
  }

  Widget _buildEmpty() => Center(child: Padding(
    padding: const EdgeInsets.all(32),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text('🔔', style: TextStyle(fontSize: 44, color: Colors.grey.shade300)),
      const SizedBox(height: 12),
      const Text("You're all caught up", style: TextStyle(
          fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF6B7280))),
      const SizedBox(height: 6),
      Text('Booking updates and weather alerts will show up here.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, color: Colors.grey.shade400, height: 1.5)),
    ]),
  ));

  Widget _buildTile(AppNotification n) {
    return Container(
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
          child: Text(n.type.emoji, style: const TextStyle(fontSize: 17)),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(n.title, style: const TextStyle(
                fontSize: 14.5, fontWeight: FontWeight.w800, color: Color(0xFF1B1B1B)))),
            Text(n.timeAgo, style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
          ]),
          const SizedBox(height: 4),
          Text(n.body, style: TextStyle(fontSize: 13.5, color: Colors.grey.shade600, height: 1.4)),
        ])),
      ]),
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
      case AppNotificationType.other:             return const Color(0xFF616161);
    }
  }
}
