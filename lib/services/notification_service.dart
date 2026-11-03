import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Color;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../firebase_options.dart';
import 'notification_api_service.dart';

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
//  Receives backend-driven FCM pushes. The app does not schedule or generate
//  business notifications; foreground FCM messages are displayed verbatim.
//  FCM setup is entirely best-effort: every
//  call in this file is wrapped so that if no Firebase project has been
//  configured yet (no google-services.json / GoogleService-Info.plist),
//  it fails silently and the rest of the app — including the REST-only
//  in-app inbox, which needs no FCM token at all — keeps working exactly
//  as before.
// ═══════════════════════════════════════════════════════════════════════════

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  /// Opens Offers when an FCM payload has `screen=offers`. Never redeems.
  static void Function()? _onOpenOffers;
  static set onOpenOffers(void Function()? cb) {
    _onOpenOffers = cb;
    if (cb != null && instance._pendingOpenOffers) {
      instance._pendingOpenOffers = false;
      cb();
    }
  }
  static void Function()? get onOpenOffers => _onOpenOffers;

  /// Opens Farm Diary for `date` / `diary_entry_id` when `screen=diary`.
  static void Function(DateTime date, String? entryId)? _onOpenDiary;
  static set onOpenDiary(void Function(DateTime date, String? entryId)? cb) {
    _onOpenDiary = cb;
    final pending = instance._pendingDiaryDate;
    if (cb != null && pending != null) {
      instance._pendingDiaryDate = null;
      final entryId = instance._pendingDiaryEntryId;
      instance._pendingDiaryEntryId = null;
      cb(pending, entryId);
    }
  }
  static void Function(DateTime date, String? entryId)? get onOpenDiary => _onOpenDiary;

  /// In-app banner while the app is in the foreground (no system tray popup).
  static void Function(String title, String body, DateTime date, String? entryId)? onForegroundDiary;

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _fcmInitialized = false;
  bool _fcmListenersInitialized = false;
  bool _fcmSessionEnabled = false;
  StreamSubscription<String>? _tokenRefreshSubscription;
  StreamSubscription<RemoteMessage>? _foregroundMessageSubscription;

  static const _chRemote = 'cropeye_farm_alerts';

  static const _kFcmTokenKey = 'fcm_device_token';

  Future<void> init() async {
    if (_initialized) return;
    if (kIsWeb) { _initialized = true; return; }

    const android = AndroidInitializationSettings('@mipmap/ic_stat_cropo');
    const ios = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _plugin.initialize(
      const InitializationSettings(android: android, iOS: ios),
      onDidReceiveNotificationResponse: (response) {
        instance._openFromPayload(_payloadMap(response.payload));
      },
    );

    final androidImpl = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidImpl?.createNotificationChannel(const AndroidNotificationChannel(
        _chRemote, 'Farm Alerts', importance: Importance.high));

    _initialized = true;
    unawaited(_listenForNotificationOpens());
  }

  Future<void> _listenForNotificationOpens() async {
    try {
      FirebaseMessaging.onMessageOpenedApp.listen((message) {
        _openFromPayload(message.data);
      });
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _openFromPayload(initial.data);
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        _openFromPayload(_payloadMap(launch!.notificationResponse?.payload));
      }
    } catch (_) {}
  }

  Map<String, dynamic> _payloadMap(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    if (raw == 'offers') return const {'screen': 'offers'};
    return const {};
  }

  void _openFromPayload(Map<String, dynamic> data) {
    final screen = data['screen']?.toString() ?? '';
    final type = data['type']?.toString() ?? '';
    if (screen == 'diary' || type == 'diary') {
      _openDiaryIfRequested(data);
      return;
    }
    _openOffersIfRequested(data);
  }

  void _openOffersIfRequested(Map<String, dynamic> data) {
    // Do not auto-redeem. The farmer must tap Redeem on Offers.
    // Do not treat screen=offers as diary.
    if (data['screen']?.toString() != 'offers') return;
    final open = onOpenOffers;
    if (open != null) {
      open();
    } else {
      _pendingOpenOffers = true;
    }
  }

  void _openDiaryIfRequested(Map<String, dynamic> data) {
    final date = _parseDiaryDate(data['date']?.toString());
    final entryId = data['diary_entry_id']?.toString();
    final open = onOpenDiary;
    if (open != null) {
      open(date, (entryId == null || entryId.isEmpty) ? null : entryId);
    } else {
      _pendingDiaryDate = date;
      _pendingDiaryEntryId = (entryId == null || entryId.isEmpty) ? null : entryId;
    }
  }

  DateTime _parseDiaryDate(String? raw) {
    final parsed = DateTime.tryParse(raw ?? '');
    if (parsed != null) return DateTime(parsed.year, parsed.month, parsed.day);
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  bool _pendingOpenOffers = false;
  DateTime? _pendingDiaryDate;
  String? _pendingDiaryEntryId;
  final Set<int> _seenInboxIds = {};
  bool _inboxSeeded = false;

  // ── FCM: call once after a successful login ─────────────────────────────
  // Requests permission, grabs the device's FCM token, registers it with
  // the backend (POST /api/farmers/fcm-token/), listens for
  // foreground pushes (shown via flutter_local_notifications, since FCM
  // itself only auto-displays in background/killed states), and listens
  // for token refresh so the backend always has the current one.
  //
  // Returns true only if a real token was obtained and registered — false
  // (silently) if Firebase isn't configured on this build, permission was
  // denied, or the backend call failed. The REST inbox/preferences flow
  // doesn't depend on this succeeding at all.
  Future<bool> initFcmAndRegister() async {
    if (kIsWeb) return false;
    if (_fcmInitialized) return true;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) return false;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
            options: DefaultFirebaseOptions.currentPlatform);
      }
    } catch (_) {
      // No google-services.json / GoogleService-Info.plist yet, or
      // Firebase project not configured — FCM push simply won't be
      // available on this build until that's added. Everything else
      // keeps working.
      return false;
    }

    try {
      final messaging = FirebaseMessaging.instance;
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      await init();
      _installFcmListeners(messaging);
      final settings = await messaging.requestPermission(
        alert: true, badge: true, sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        return false;
      }

      final token = await messaging.getToken();
      if (token == null) return false;
      _fcmSessionEnabled = true;

      final ok = await NotificationApiService.registerDeviceToken(
        token, platform: _platformString(),
      );
      if (ok) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kFcmTokenKey, token);
      }

      _fcmInitialized = ok;
      return ok;
    } catch (_) {
      return false;
    }
  }

  // ── FCM: call on logout ──────────────────────────────────────────────────
  Future<void> removeFcmRegistration() async {
    if (kIsWeb) return;
    // deleteToken may trigger a rotation event; don't re-register during logout.
    _fcmSessionEnabled = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString(_kFcmTokenKey) ??
          await FirebaseMessaging.instance.getToken();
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

  void _installFcmListeners(FirebaseMessaging messaging) {
    if (_fcmListenersInitialized) return;
    _fcmListenersInitialized = true;

    _tokenRefreshSubscription = messaging.onTokenRefresh.listen((newToken) async {
      if (!_fcmSessionEnabled) return;
      final registered = await NotificationApiService.registerDeviceToken(
        newToken, platform: _platformString(),
      );
      if (registered) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kFcmTokenKey, newToken);
      }
    });

    _foregroundMessageSubscription = FirebaseMessaging.onMessage.listen((message) {
      final data = message.data;
      final title = message.notification?.title ??
          data['title']?.toString() ?? data['notification_title']?.toString();
      final body = message.notification?.body ??
          data['body']?.toString() ?? data['notification_body']?.toString();
      final screen = data['screen']?.toString() ?? '';
      final type = data['type']?.toString() ?? '';
      final isDiary = screen == 'diary' || type == 'diary';
      if (isDiary) {
        final date = _parseDiaryDate(data['date']?.toString());
        final entryId = data['diary_entry_id']?.toString();
        onForegroundDiary?.call(
          title ?? '',
          body ?? '',
          date,
          (entryId == null || entryId.isEmpty) ? null : entryId,
        );
        return;
      }
      if ((title == null || title.isEmpty) && (body == null || body.isEmpty)) return;
      unawaited(_show(
        5001, _chRemote, 'Farm Alerts', title ?? '', body ?? '',
        payload: jsonEncode(data),
      ));
    });
  }

  /// Poll GET /api/notifications/ while the app is open. New diary inbox
  /// rows become an in-app banner — never a system tray popup.
  Future<void> pollDiaryInbox() async {
    try {
      final items = await NotificationApiService.getInbox(page: 1, pageSize: 20);
      if (!_inboxSeeded) {
        _seenInboxIds.addAll(items.map((n) => n.id));
        _inboxSeeded = true;
        return;
      }
      for (final n in items) {
        if (_seenInboxIds.contains(n.id)) continue;
        _seenInboxIds.add(n.id);
        if (n.isRead || !n.isDiary) continue;
        final date = _parseDiaryDate(n.date);
        onForegroundDiary?.call(n.title, n.body, date, n.diaryEntryId);
      }
    } catch (_) {}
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

  Future<void> _show(int id, String chId, String chName,
      String title, String body, {String? payload}) async {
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
          ),
          payload: payload);
    } catch (_) {}
  }

}
