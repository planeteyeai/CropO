import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'streak_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  NOTIFICATION SERVICE
//  Uses flutter_local_notifications only (no workmanager).
//  Background task: notifications are scheduled when the app is open.
//  When the app is closed, flutter_local_notifications can still deliver
//  scheduled notifications on Android/iOS without any background process.
// ═══════════════════════════════════════════════════════════════════════════

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  static const _chFarm   = 'cropeye_farm';
  static const _chStreak = 'cropeye_streak';
  static const _chAlert  = 'cropeye_alerts';

  Future<void> init() async {
    if (_initialized) return;
    if (kIsWeb) { _initialized = true; return; }

    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    await _plugin.initialize(const InitializationSettings(android: android, iOS: ios));

    final androidImpl = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidImpl?.requestNotificationsPermission();
    await androidImpl?.createNotificationChannel(const AndroidNotificationChannel(
        _chFarm, 'Farm Reminders', importance: Importance.high));
    await androidImpl?.createNotificationChannel(const AndroidNotificationChannel(
        _chStreak, 'Streak Reminders', importance: Importance.high));
    await androidImpl?.createNotificationChannel(const AndroidNotificationChannel(
        _chAlert, 'Farm Alerts', importance: Importance.max));

    _initialized = true;
  }

  // No-op — background tasks removed (workmanager incompatible)
  Future<void> registerBackgroundTasks() async {}

  Future<void> cancelAll() async {
    if (kIsWeb) return;
    await _plugin.cancelAll();
  }

  // Called on app open — shows reminder if not opened today
  Future<void> scheduleStreakReminder() async {
    if (kIsWeb) return;
    await init();
    final message = await StreakService.instance.reminderMessage();
    if (message == null) return;
    final streak = StreakService.instance.currentStreak;
    await _show(1001, _chStreak, 'Streak Reminders',
        '${StreakService.streakEmoji(streak)} CropEye Streak', message);
  }

  // Show push notifications for critical/high alerts
  Future<void> showAlertNotifications(List<Map<String, dynamic>> alerts) async {
    if (kIsWeb) return;
    await init();
    if (alerts.isEmpty) return;
    final critical = alerts.where((a) => a['severity'] == 'critical').length;
    final high     = alerts.where((a) => a['severity'] == 'high').length;
    if (critical + high == 0) return;
    final top = alerts.firstWhere(
        (a) => a['severity'] == 'critical' || a['severity'] == 'high',
        orElse: () => alerts.first);
    await _show(2001, _chAlert, 'Farm Alerts',
        '${_emoji(top['type'] as String? ?? '')} ${top['title'] ?? 'Farm Alert'}',
        critical > 0
            ? '$critical critical alert${critical > 1 ? "s" : ""} need immediate attention'
            : '${top['message'] ?? 'Check your farm now'}');
  }

  // Show farm reminder (called on app open if morning time)
  Future<void> showDailyFarmReminder() async {
    if (kIsWeb) return;
    await init();
    final prefs = await SharedPreferences.getInstance();
    final fields = prefs.getStringList('_fieldNames') ?? [];
    final name = fields.isNotEmpty ? fields.first : 'your field';
    await _show(3001, _chFarm, 'Farm Reminders',
        '🌾 Good morning! Farm check time',
        'Check $name — soil moisture, pest risk and market prices updated.');
  }

  // Show streak warning if not opened today (called on app open)
  Future<void> showStreakReminderBackground() async {
    if (kIsWeb) return;
    await init();
    final prefs   = await SharedPreferences.getInstance();
    final lastStr = prefs.getString('last_open_date') ?? '';
    final today   = DateTime.now().toIso8601String().substring(0, 10);
    if (lastStr == today) return;
    final streak = prefs.getInt('current_streak') ?? 0;
    await _show(4001, _chStreak, 'Streak Reminders',
        '${StreakService.streakEmoji(streak)} Your $streak-day streak is at risk!',
        'Open CropEye before midnight to keep your farming streak alive.');
  }

  Future<void> showCachedAlertSummary() async {
    if (kIsWeb) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('alerts_cache_json');
    if (raw == null) return;
    try {
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      await showAlertNotifications(list);
    } catch (_) {}
  }

  Future<void> _show(int id, String chId, String chName,
      String title, String body) async {
    if (kIsWeb) return;
    try {
      await _plugin.show(id, title, body,
          NotificationDetails(
            android: AndroidNotificationDetails(chId, chName,
                importance: Importance.high, priority: Priority.high,
                icon: '@mipmap/ic_launcher',
                styleInformation: BigTextStyleInformation(body)),
            iOS: const DarwinNotificationDetails(
                presentAlert: true, presentBadge: true, presentSound: true),
          ));
    } catch (_) {}
  }

  String _emoji(String type) {
    switch (type) {
      case 'pest': return '🐛';
      case 'water': return '💧';
      case 'soil': return '🟤';
      case 'growth': return '🌱';
      case 'weather': return '⛅';
      case 'harvest': return '🌾';
      default: return '⚠️';
    }
  }
}
