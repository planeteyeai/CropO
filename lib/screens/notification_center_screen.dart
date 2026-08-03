import 'package:flutter/material.dart';
import '../constants/app_constants.dart';
import '../services/notification_center_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  NOTIFICATION CENTER SCREEN
//  Full-screen list of in-app notifications with read/unread state.
// ═══════════════════════════════════════════════════════════════════════════

class NotificationCenterScreen extends StatefulWidget {
  const NotificationCenterScreen({super.key});

  @override
  State<NotificationCenterScreen> createState() =>
      _NotificationCenterScreenState();
}

class _NotificationCenterScreenState extends State<NotificationCenterScreen> {
  List<AppNotification> _notifs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = await NotificationCenterService.getAll();
    if (mounted) setState(() { _notifs = all; _loading = false; });
    // Mark all read once opened
    await NotificationCenterService.markAllRead();
  }

  IconData _iconFor(NotifCategory cat) {
    switch (cat) {
      case NotifCategory.weather: return Icons.wb_cloudy_rounded;
      case NotifCategory.market:  return Icons.trending_up_rounded;
      case NotifCategory.pest:    return Icons.bug_report_rounded;
      case NotifCategory.soil:    return Icons.terrain_rounded;
      case NotifCategory.system:  return Icons.notifications_rounded;
    }
  }

  Color _colorFor(NotifCategory cat) {
    switch (cat) {
      case NotifCategory.weather: return const Color(0xFF0288D1);
      case NotifCategory.market:  return const Color(0xFF43A047);
      case NotifCategory.pest:    return const Color(0xFFE53935);
      case NotifCategory.soil:    return const Color(0xFF8D6E63);
      case NotifCategory.system:  return const Color(0xFF6A1B9A);
    }
  }

  String _timeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1)  return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24)   return '${diff.inHours}h ago';
    if (diff.inDays < 7)     return '${diff.inDays}d ago';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0.5,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded,
              size: 18, color: AppColors.textDark),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Notifications',
          style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: AppColors.textDark),
        ),
        actions: [
          if (_notifs.isNotEmpty)
            TextButton(
              onPressed: () async {
                await NotificationCenterService.clearAll();
                if (mounted) setState(() => _notifs = []);
              },
              child: const Text('Clear all',
                  style: TextStyle(
                      fontSize: 13,
                      color: AppColors.primary,
                      fontWeight: FontWeight.w600)),
            ),
        ],
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.primary))
          : _notifs.isEmpty
              ? _buildEmpty()
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  itemCount: _notifs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) => _buildTile(_notifs[i]),
                ),
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.notifications_off_outlined,
            size: 56, color: AppColors.textLight.withOpacity(0.4)),
        const SizedBox(height: 12),
        const Text('No notifications yet',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppColors.textLight)),
        const SizedBox(height: 4),
        const Text('Weather alerts and updates will appear here.',
            style: TextStyle(fontSize: 13, color: AppColors.textLight)),
      ]),
    );
  }

  Widget _buildTile(AppNotification n) {
    final color = _colorFor(n.category);
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ListTile(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: color.withOpacity(0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(_iconFor(n.category), color: color, size: 20),
        ),
        title: Row(children: [
          Expanded(
            child: Text(n.title,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight:
                        n.isRead ? FontWeight.w600 : FontWeight.w800,
                    color: AppColors.textDark)),
          ),
          if (!n.isRead)
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                  color: color, shape: BoxShape.circle),
            ),
        ]),
        subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 3),
              Text(n.body,
                  style: const TextStyle(
                      fontSize: 13, color: AppColors.textLight),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Text(_timeAgo(n.timestamp),
                  style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textLight.withOpacity(0.7))),
            ]),
      ),
    );
  }
}
