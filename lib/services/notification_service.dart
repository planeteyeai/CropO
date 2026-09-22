import 'dart:convert';
import 'dart:ui' show Color;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:shared_preferences/shared_preferences.dart';
import '../firebase_options.dart';
import 'notification_api_service.dart';
import 'streak_service.dart';
import 'analytics_service.dart';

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
  static const _chDiary  = 'cropeye_diary_reminders';

  static const _kFcmTokenKey = 'fcm_device_token';

  Future<void> init() async {
    if (_initialized) return;
    if (kIsWeb) { _initialized = true; return; }

    const android = AndroidInitializationSettings('@mipmap/ic_stat_cropo');
    const ios = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    await _plugin.initialize(const InitializationSettings(android: android, iOS: ios));

    // Timezone database — needed for zonedSchedule() below, which is how
    // a diary reminder (e.g. "irrigate at 5pm") actually fires at that
    // wall-clock time. Cheap and safe to call every init(); the package
    // itself no-ops on a repeat call with the same data. Hardcoded to
    // IST rather than device-detected — this app's whole audience is
    // Indian farmers, and detecting the local zone would need a new
    // plugin dependency for a fixed-in-practice value.
    tz_data.initializeTimeZones();
    try {
      tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
    } catch (_) {
      // Timezone data didn't include this location for some reason —
      // fall back to whatever tz's own default is rather than crashing
      // init(); reminders would then fire relative to UTC instead.
    }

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
    await androidImpl?.createNotificationChannel(const AndroidNotificationChannel(
        _chDiary, 'Diary Reminders', importance: Importance.high));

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
      await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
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
        // Track notification received
        AnalyticsService.logNotificationReceive(
          notificationType: message.data['type']?.toString() ?? 'push',
          campaignId: message.data['campaign_id']?.toString() ?? '',
        );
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
                icon: '@mipmap/ic_stat_cropo',
                // Small icon (above) is forced monochrome by Android
                // 5.0+ regardless of what's referenced — this large icon
                // is what actually shows in color, in the bigger slot to
                // the right of the notification.
                largeIcon: const DrawableResourceAndroidBitmap('ic_stat_cropo_large'),
                color: const Color(0xFF2E7D32),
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

  /// Deterministic 32-bit notification ID from a diary entry's numeric
  /// string id (entry ids are DateTime.now().microsecondsSinceEpoch as a
  /// string) — flutter_local_notifications requires IDs to fit in a
  /// signed 32-bit int, and the raw microsecond timestamp is far larger
  /// than that. Same entry id always maps to the same notification id,
  /// so scheduling and later cancelling always agree on which one to touch.
  int _diaryNotificationId(String entryId) {
    final n = int.tryParse(entryId) ?? entryId.hashCode;
    return n % 2147483647;
  }

  /// Schedules a local reminder for a future-dated diary entry (e.g. "8am
  /// tomorrow: irrigate the eastern block"). Delivery is best-effort/
  /// approximate (AndroidScheduleMode.inexactAllowWhileIdle) rather than
  /// to-the-second exact — that avoids needing Android 12+'s special
  /// SCHEDULE_EXACT_ALARM permission, and a farming reminder being a few
  /// minutes off doesn't meaningfully matter the way, say, an alarm clock
  /// would. Silently does nothing if the time given has already passed.
  Future<void> scheduleDiaryReminder({
    required String entryId,
    required DateTime when,
    required String title,
    required String body,
  }) async {
    if (kIsWeb) return;
    if (!when.isAfter(DateTime.now())) return;
    await init();
    try {
      final scheduled = tz.TZDateTime.from(when, tz.local);
      await _plugin.zonedSchedule(
        _diaryNotificationId(entryId),
        title,
        body,
        scheduled,
        NotificationDetails(
          android: AndroidNotificationDetails(_chDiary, 'Diary Reminders',
              importance: Importance.high, priority: Priority.high,
              icon: '@mipmap/ic_stat_cropo',
              largeIcon: const DrawableResourceAndroidBitmap('ic_stat_cropo_large'),
              color: const Color(0xFF2E7D32),
              styleInformation: BigTextStyleInformation(body)),
          iOS: const DarwinNotificationDetails(
              presentAlert: true, presentBadge: true, presentSound: true),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    } catch (_) {
      // Scheduling failed (e.g. permission revoked, platform quirk) —
      // the diary entry itself is still saved either way; only the
      // reminder notification is best-effort.
    }
  }

  /// Cancels a previously scheduled diary reminder — called when that
  /// entry is edited to a different time, moved to the past, or deleted,
  /// so a stale reminder never fires for something that no longer applies.
  Future<void> cancelDiaryReminder(String entryId) async {
    if (kIsWeb) return;
    try {
      await _plugin.cancel(_diaryNotificationId(entryId));
    } catch (_) {}
  }
}
