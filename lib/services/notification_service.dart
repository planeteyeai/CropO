import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'notification_api_service.dart';
import 'streak_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  Background FCM handler — MUST be a top-level (or static) function per
//  the firebase_messaging plugin's requirements, since it runs in its own
//  isolate when a push arrives while the app is fully killed. Deliberately
//  does nothing beyond what the OS already does by default (show the
//  notification tray entry) — no Flutter UI, plugins, or app state are
//  reliably available in this isolate.
// ═══════════════════════════════════════════════════════════════════════════
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {}

// ═══════════════════════════════════════════════════════════════════════════
//  NOTIFICATION SERVICE
//  Uses flutter_local_notifications for locally-triggered reminders, and
//  (optionally) Firebase Cloud Messaging for backend-driven daily push —
//  see notifications/API.txt. FCM setup is entirely best-effort: every
//  call in this file is wrapped so that if no Firebase project has been
//  configured yet (no google-services.json / GoogleService-Info.plist),
//  it fails silently and the rest of the app — including the REST-only
//  in-app inbox, which needs no FCM token at all — keeps working exactly
//  as before.
// ═══════════════════════════════════════════════════════════════════════════

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _fcmInitialized = false;

  static const _chFarm   = 'cropeye_farm';
  static const _chStreak = 'cropeye_streak';
  static const _chAlert  = 'cropeye_alerts';
  static const _chRemote = 'cropeye_remote';

  static const _kFcmTokenKey = 'fcm_device_token';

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
    await androidImpl?.createNotificationChannel(const AndroidNotificationChannel(
        _chRemote, 'Farm Updates', importance: Importance.high));

    _initialized = true;
  }

  // ── FCM: call once after a successful login ─────────────────────────────
  // Requests permission, grabs the device's FCM token, registers it with
  // the backend (POST /api/notifications/device-token/), listens for
  // foreground pushes (shown via flutter_local_notifications, since FCM
  // itself only auto-displays in background/killed states), and listens
  // for token refresh so the backend always has the current one.
  //
  // Returns true only if a real token was obtained and registered — false
  // (silently) if Firebase isn't configured on this build, permission was
  // denied, or the backend call failed. The REST inbox/preferences flow
  // doesn't depend on this succeeding at all.
  Future<bool> initFcmAndRegister() async {
    if (kIsWeb || _fcmInitialized) return false;
    try {
      await Firebase.initializeApp();
    } catch (_) {
      // No google-services.json / GoogleService-Info.plist yet, or
      // Firebase project not configured — FCM push simply won't be
      // available on this build until that's added. Everything else
      // keeps working.
      return false;
    }

    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(
        alert: true, badge: true, sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        return false;
      }

      final token = await messaging.getToken();
      if (token == null) return false;

      await init(); // ensure local-notifications channels exist for foreground display
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      final ok = await NotificationApiService.registerDeviceToken(
        token, platform: _platformString(),
      );
      if (ok) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kFcmTokenKey, token);
      }

      // Re-register whenever the OS rotates the token — the backend must
      // always have the current one or pushes silently stop arriving.
      messaging.onTokenRefresh.listen((newToken) async {
        final refreshedOk = await NotificationApiService.registerDeviceToken(
          newToken, platform: _platformString(),
        );
        if (refreshedOk) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_kFcmTokenKey, newToken);
        }
      });

      // Foreground: FCM doesn't auto-show a tray notification while the
      // app is open, so surface it ourselves via the same local-
      // notifications channel other reminders already use.
      FirebaseMessaging.onMessage.listen((message) {
        final n = message.notification;
        if (n == null) return;
        _show(5001, _chRemote, 'Farm Updates',
            n.title ?? 'CropO', n.body ?? '');
      });

      _fcmInitialized = ok;
      return ok;
    } catch (_) {
      return false;
    }
  }

  // ── FCM: call on logout ──────────────────────────────────────────────────
  Future<void> removeFcmRegistration() async {
    if (kIsWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString(_kFcmTokenKey);
      if (token != null) {
        await NotificationApiService.removeDeviceToken(token);
        await prefs.remove(_kFcmTokenKey);
      }
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {
      // Best-effort — if this fails, the stale token just sits unused on
      // the backend until it's overwritten by the next login elsewhere.
    }
    _fcmInitialized = false;
  }

  String _platformString() {
    if (kIsWeb) return 'web';
    return defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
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
