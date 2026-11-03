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
        'Accept': 'application/json',
        ...AppEnv.farmerApiAuthHeaders(farmerJwt: ApiService.accessToken),
        if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io'))
          'ngrok-skip-browser-warning': 'true',
      };

  // ── 2.1 Register device token ─────────────────────────────────────────
  static Future<bool> registerDeviceToken(
    String fcmToken, {
    String platform = 'android',
  }) async {
    if ((ApiService.accessToken ?? '').isEmpty || fcmToken.isEmpty) return false;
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
      return r.statusCode == 200 || r.statusCode == 201 || r.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  // ── 2.2 Remove device token ────────────────────────────────────────────
  static Future<bool> removeDeviceToken(String fcmToken) async {
    if ((ApiService.accessToken ?? '').isEmpty || fcmToken.isEmpty) return false;
    try {
      final r = await http
          .delete(
            Uri.parse('$_base/api/farmers/fcm-token/'),
            headers: _headers,
            body: jsonEncode({'token': fcmToken}),
          )
          .timeout(const Duration(seconds: 15));
      return r.statusCode == 200 || r.statusCode == 204;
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
      final decoded = jsonDecode(r.body);
      List data = const [];
      if (decoded is List) {
        data = decoded;
      } else if (decoded is Map) {
        final inner = decoded['data'] ?? decoded['results'];
        if (inner is List) data = inner;
      }
      return data
          .whereType<Map>()
          .map((e) => BackendNotification.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  // ── 2.6 Mark one notification as read ──────────────────────────────────
  static Future<bool> markRead(int id) async {
    try {
      final patched = await http
          .patch(
            Uri.parse('$_base/api/notifications/$id/'),
            headers: _headers,
            body: jsonEncode({'is_read': true}),
          )
          .timeout(const Duration(seconds: 15));
      if (patched.statusCode == 200 || patched.statusCode == 204) return true;
    } catch (_) {}
    try {
      final r = await http
          .post(Uri.parse('$_base/api/notifications/$id/read/'),
              headers: _headers)
          .timeout(const Duration(seconds: 15));
      return r.statusCode == 200 || r.statusCode == 204;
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
  final String type; // e.g. 'daily_morning', 'daily_night', 'diary'
  final Map<String, dynamic> data;
  final bool isRead;
  final DateTime createdAt;
  final String screen;
  final String? diaryEntryId;
  final String? date;

  const BackendNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.type,
    required this.data,
    required this.isRead,
    required this.createdAt,
    this.screen = '',
    this.diaryEntryId,
    this.date,
  });

  bool get isDiary =>
      screen == 'diary' || type == 'diary' || (diaryEntryId != null && diaryEntryId!.isNotEmpty);

  factory BackendNotification.fromJson(Map<String, dynamic> j) {
    final data = (j['data'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    String? pick(String key) {
      final top = j[key]?.toString();
      if (top != null && top.isNotEmpty) return top;
      final nested = data[key]?.toString();
      if (nested != null && nested.isNotEmpty) return nested;
      return null;
    }
    return BackendNotification(
      id: (j['id'] as num?)?.toInt() ?? 0,
      title: j['title']?.toString() ?? '',
      body: j['body']?.toString() ?? '',
      type: j['type']?.toString() ?? '',
      data: data,
      isRead: j['is_read'] as bool? ?? false,
      createdAt: DateTime.tryParse(j['created_at']?.toString() ?? '') ??
          DateTime.now(),
      screen: pick('screen') ?? '',
      diaryEntryId: pick('diary_entry_id'),
      date: pick('date'),
    );
  }
}
