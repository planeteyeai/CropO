import 'dart:convert';
import 'package:http/http.dart' as http;

import '../config/app_env.dart';
import 'api_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  NOTIFICATION API SERVICE
//
//  Thin REST client for the backend's daily-notifications feature — see
//  notifications/API.txt / the integration guide doc. Covers all 7
//  endpoints: register/remove device token, get/update preferences,
//  inbox list, mark-read, unread count.
//
//  Auth: reuses ApiService.accessToken (the same farmer JWT every other
//  screen already authenticates with) — no separate login flow needed.
//
//  Every method returns null (or an empty/default value) on failure
//  instead of throwing, consistent with how the rest of this app treats
//  network calls — a notifications hiccup should never crash a screen
//  or block anything else.
// ═══════════════════════════════════════════════════════════════════════════
class NotificationApiService {
  NotificationApiService._();

  static String get _base => AppEnv.notificationsApiBaseUrl;

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (ApiService.accessToken != null)
          'Authorization': 'Bearer ${ApiService.accessToken}',
      };

  // ── 2.1 Register device token ─────────────────────────────────────────
  static Future<bool> registerDeviceToken(
    String fcmToken, {
    String platform = 'android',
  }) async {
    try {
      final r = await http
          .post(
            // Was /api/notifications/device-token/ with a 'platform' field —
            // the real backend spec is /api/farmers/fcm-token/ with
            // 'device_type'. Fixed to match exactly.
            Uri.parse('$_base/api/farmers/fcm-token/'),
            headers: _headers,
            body: jsonEncode({'token': fcmToken, 'device_type': platform}),
          )
          .timeout(const Duration(seconds: 15));
      return r.statusCode == 200 || r.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  // ── 2.2 Remove device token ────────────────────────────────────────────
  static Future<bool> removeDeviceToken(String fcmToken) async {
    try {
      final r = await http
          .delete(
            Uri.parse('$_base/api/farmers/fcm-token/'),
            headers: _headers,
            body: jsonEncode({'token': fcmToken}),
          )
          .timeout(const Duration(seconds: 15));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // ── 2.3 / 2.4 Preferences ───────────────────────────────────────────────
  static Future<NotificationPrefs?> getPreferences() async {
    try {
      final r = await http
          .get(Uri.parse('$_base/api/notifications/preferences/'),
              headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      if (body['success'] != true) return null;
      return NotificationPrefs.fromJson(
          body['data'] as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static Future<NotificationPrefs?> updatePreferences({
    bool? morningEnabled,
    bool? nightEnabled,
    String? timezone,
  }) async {
    try {
      final r = await http
          .patch(
            Uri.parse('$_base/api/notifications/preferences/'),
            headers: _headers,
            body: jsonEncode({
              if (morningEnabled != null) 'morning_enabled': morningEnabled,
              if (nightEnabled != null) 'night_enabled': nightEnabled,
              if (timezone != null) 'timezone': timezone,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      if (body['success'] != true) return null;
      return NotificationPrefs.fromJson(
          body['data'] as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  // ── 2.5 Inbox list ──────────────────────────────────────────────────────
  static Future<List<BackendNotification>> getInbox({
    bool unreadOnly = false,
    int page = 1,
    int pageSize = 20,
  }) async {
    try {
      final q = {
        if (unreadOnly) 'unread': 'true',
        'page': '$page',
        'page_size': '$pageSize',
      };
      final uri = Uri.parse('$_base/api/notifications/')
          .replace(queryParameters: q);
      final r = await http.get(uri, headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return [];
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      if (body['success'] != true) return [];
      final data = body['data'] as List? ?? [];
      return data
          .whereType<Map<String, dynamic>>()
          .map(BackendNotification.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  // ── 2.6 Mark one notification as read ──────────────────────────────────
  static Future<bool> markRead(int id) async {
    try {
      final r = await http
          .post(Uri.parse('$_base/api/notifications/$id/read/'),
              headers: _headers)
          .timeout(const Duration(seconds: 15));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // ── 2.7 Unread badge count ──────────────────────────────────────────────
  static Future<int> unreadCount() async {
    try {
      final r = await http
          .get(Uri.parse('$_base/api/notifications/unread-count/'),
              headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return 0;
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      if (body['success'] != true) return 0;
      return (body['data']?['unread_count'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }
}

class NotificationPrefs {
  final bool morningEnabled;
  final bool nightEnabled;
  final String timezone;

  const NotificationPrefs({
    required this.morningEnabled,
    required this.nightEnabled,
    required this.timezone,
  });

  factory NotificationPrefs.fromJson(Map<String, dynamic> j) =>
      NotificationPrefs(
        morningEnabled: j['morning_enabled'] as bool? ?? true,
        nightEnabled: j['night_enabled'] as bool? ?? true,
        timezone: j['timezone'] as String? ?? 'Asia/Kolkata',
      );
}

class BackendNotification {
  final int id;
  final String title;
  final String body;
  final String type; // e.g. 'daily_morning', 'daily_night'
  final Map<String, dynamic> data;
  final bool isRead;
  final DateTime createdAt;

  const BackendNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.type,
    required this.data,
    required this.isRead,
    required this.createdAt,
  });

  factory BackendNotification.fromJson(Map<String, dynamic> j) =>
      BackendNotification(
        id: (j['id'] as num?)?.toInt() ?? 0,
        title: j['title']?.toString() ?? '',
        body: j['body']?.toString() ?? '',
        type: j['type']?.toString() ?? '',
        data: (j['data'] as Map?)?.cast<String, dynamic>() ?? const {},
        isRead: j['is_read'] as bool? ?? false,
        createdAt: DateTime.tryParse(j['created_at']?.toString() ?? '') ??
            DateTime.now(),
      );
}
