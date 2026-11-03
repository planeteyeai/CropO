import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import 'notification_api_service.dart';
import 'weather_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  NOTIFICATION CENTER — in-app feed behind the bell icon next to the
//  profile avatar.
//
//  IMPORTANT: booking/quotation notifications come from the REAL backend
//  feed (GET /api/farmers/notifications/, via ApiService.getFarmerNotifications())
//  — the same endpoint market_storage_screen.dart's own bell already uses.
//  An earlier version of this service tried to detect booking changes by
//  polling and diffing the farmer's booking list client-side; that was
//  disconnected from the real notification the backend already generates
//  (and only fired after two separate app opens, never on the first
//  change). This version fetches the real feed directly instead.
//
//  Only weather alerts are still generated locally, since there's no
//  weather-alert concept on the backend — those are derived from the
//  field's live WeatherData, once per day.
//
//  Two more categories are modeled below (subsidyNews, youtubeVideo) but
//  are NOT wired to any generator — there's no subsidy/news feed or
//  YouTube API configured in this project, and inventing fake notifications
//  for those would mislead the farmer.
// ═══════════════════════════════════════════════════════════════════════════

enum AppNotificationType {
  bookingAccepted,
  bookingRejected,
  quotationReceived,
  weatherAlert,
  subsidyNews,   // modeled, not yet generated — see note above
  youtubeVideo,  // modeled, not yet generated — see note above
  dailyMorning,  // backend daily push — see notifications/API.txt
  dailyNight,    // backend daily push — see notifications/API.txt
  diary,         // farm diary reminder from GET /api/notifications/
  other,
}

extension AppNotificationTypeX on AppNotificationType {
  String get emoji {
    switch (this) {
      case AppNotificationType.bookingAccepted:   return '✅';
      case AppNotificationType.bookingRejected:   return '❌';
      case AppNotificationType.quotationReceived: return '💰';
      case AppNotificationType.weatherAlert:      return '🌧️';
      case AppNotificationType.subsidyNews:       return '📰';
      case AppNotificationType.youtubeVideo:      return '▶️';
      case AppNotificationType.dailyMorning:      return '☀️';
      case AppNotificationType.dailyNight:        return '🌙';
      case AppNotificationType.diary:             return '📔';
      case AppNotificationType.other:             return '🔔';
    }
  }
}

/// Maps the backend's free-text `notification_type` field (e.g.
/// "booking_accepted", "quote_requested", "rejected") onto our type enum.
AppNotificationType _typeFromBackend(String raw) {
  final t = raw.toLowerCase();
  // Checked first: 'farmer_declined_quote' and 'invitation_declined' would
  // otherwise be caught by the 'quot' / 'accept'-style rules below (a
  // farmer DECLINING a quote was shown to the warehouse as "Quotation
  // received").
  if (t.contains('declin')) return AppNotificationType.bookingRejected;
  if (t.contains('accept')) return AppNotificationType.bookingAccepted;
  if (t.contains('reject') || t.contains('cancel')) return AppNotificationType.bookingRejected;
  if (t.contains('quot') || t.contains('price')) return AppNotificationType.quotationReceived;
  return AppNotificationType.other;
}

class AppNotification {
  final String id;
  final AppNotificationType type;
  final String title;
  final String body;
  final DateTime timestamp;
  final bool read;
  final int? backendId; // non-null for notifications sourced from the real API — needed to mark them read there
  final String? source; // 'vehicle' or 'rack' — which endpoint this came from (they're independent id spaces)
  final String? screen;
  final String? diaryEntryId;
  final String? diaryDate;

  const AppNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.timestamp,
    this.read = false,
    this.backendId,
    this.source,
    this.screen,
    this.diaryEntryId,
    this.diaryDate,
  });

  bool get opensDiary =>
      screen == 'diary' || type == AppNotificationType.diary;

  AppNotification copyWith({bool? read}) => AppNotification(
    id: id, type: type, title: title, body: body, timestamp: timestamp,
    read: read ?? this.read, backendId: backendId, source: source,
    screen: screen, diaryEntryId: diaryEntryId, diaryDate: diaryDate,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'title': title,
    'body': body,
    'timestamp': timestamp.toIso8601String(),
    'read': read,
  };

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
    id: j['id'] as String,
    type: AppNotificationType.values.firstWhere(
        (t) => t.name == (j['type'] as String? ?? ''), orElse: () => AppNotificationType.other),
    title: j['title'] as String? ?? '',
    body: j['body'] as String? ?? '',
    timestamp: DateTime.tryParse(j['timestamp'] as String? ?? '') ?? DateTime.now(),
    read: j['read'] as bool? ?? false,
  );

  /// Builds a notification from one item of ApiService.getAllFarmerNotifications()
  /// (already tagged with '_source': 'vehicle' | 'rack').
  factory AppNotification.fromBackend(Map<String, dynamic> j) {
    final rawType = j['notification_type']?.toString() ?? '';
    final type = _typeFromBackend(rawType);
    final rawId = j['id'];
    final backendId = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
    final source = j['_source']?.toString();
    return AppNotification(
      id: 'backend_${source}_${backendId ?? j.hashCode}',
      type: type,
      title: switch (type) {
        AppNotificationType.bookingAccepted   => 'Booking accepted',
        AppNotificationType.bookingRejected   => 'Booking update',
        AppNotificationType.quotationReceived => 'Quotation received',
        _                                     => 'Notification',
      },
      body: j['message']?.toString() ?? '',
      timestamp: DateTime.tryParse(j['created_at']?.toString() ?? '') ?? DateTime.now(),
      read: j['is_read'] == true,
      backendId: backendId,
      source: source,
    );
  }

  /// Builds a notification from the daily-push inbox — see
  /// notifications/API.txt. 'daily_push' as the source tag distinguishes
  /// these from the vehicle/rack backend feed above when routing
  /// mark-as-read calls to the right endpoint.
  factory AppNotification.fromDailyPush(BackendNotification b) {
    final type = b.isDiary
        ? AppNotificationType.diary
        : switch (b.type) {
            'daily_morning' => AppNotificationType.dailyMorning,
            'daily_night'   => AppNotificationType.dailyNight,
            'diary'         => AppNotificationType.diary,
            _               => AppNotificationType.other,
          };
    return AppNotification(
      id: 'daily_push_${b.id}',
      type: type,
      title: b.title,
      body: b.body,
      timestamp: b.createdAt,
      read: b.isRead,
      backendId: b.id,
      source: 'daily_push',
      screen: b.screen.isEmpty ? null : b.screen,
      diaryEntryId: b.diaryEntryId,
      diaryDate: b.date,
    );
  }

  String get timeAgo {
    final d = DateTime.now().difference(timestamp);
    if (d.inMinutes < 1) return 'Just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    if (d.inDays < 7) return '${d.inDays}d ago';
    return '${timestamp.day}/${timestamp.month}/${timestamp.year}';
  }
}

class NotificationCenterService {
  static const _kLocalAlerts = 'app_notifications_local_v2'; // weather alerts only now
  static const _kWeatherAlertDate = 'notif_weather_alert_date_v1';
  static const _maxStored = 100;

  /// Full merged feed: real backend notifications + daily-push inbox +
  /// local weather alerts, newest first.
  static Future<List<AppNotification>> getAll() async {
    List<AppNotification> backend = [];
    try {
      final raw = await ApiService.getAllFarmerNotifications();
      backend = raw.map(AppNotification.fromBackend).toList();
    } catch (_) {
      // Network hiccup — fall through with just the local alerts below
      // rather than showing an error for the whole feed.
    }

    List<AppNotification> dailyPush = [];
    try {
      final raw = await NotificationApiService.getInbox(pageSize: 20);
      dailyPush = raw.map(AppNotification.fromDailyPush).toList();
    } catch (_) {
      // Same — a hiccup here shouldn't blank out everything else.
    }

    final local = await _getLocalAlerts();
    final all = [...backend, ...dailyPush, ...local]
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return all;
  }

  // ── Unread tracking — driven by a local "last seen" timestamp ───────────
  // The backend's own is_read flag isn't used for the badge count anymore.
  // We still call markNotificationRead() best-effort (in case anything else
  // relies on it), but the badge itself is computed purely from "how many
  // notifications are newer than the last time this farmer opened the
  // notification screen" — a value we control end-to-end, so the badge
  // can't get stuck showing a stale count if that backend call doesn't
  // behave the way we expect.
  static const _kLastSeenAt = 'notif_last_seen_at_v1';

  static Future<DateTime?> _lastSeenAt() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kLastSeenAt);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  static Future<int> unreadCount() async {
    final all = await getAll();
    final lastSeen = await _lastSeenAt();
    if (lastSeen == null) {
      // Never opened the notification screen before — fall back to
      // whatever the backend says is unread for the very first check.
      return all.where((n) => !n.read).length;
    }
    return all.where((n) => n.timestamp.isAfter(lastSeen)).length;
  }

  /// Call when the farmer opens/views the notification list. Immediately
  /// and reliably zeroes the badge (local timestamp write — no network
  /// round-trip needed), and best-effort informs the backend too.
  static Future<void> markAllRead() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLastSeenAt, DateTime.now().toIso8601String());

    // Best-effort backend sync — doesn't block or affect our own badge,
    // since that's now driven by the local timestamp above. Kept so any
    // other screen reading the backend's is_read flag directly (e.g.
    // market_storage_screen's own bell) can benefit too.
    () async {
      final all = await getAll();
      for (final n in all.where((n) => !n.read && n.backendId != null)) {
        if (n.source == 'rack') {
          ApiService.markRackNotificationRead(n.backendId!);
        } else if (n.source == 'daily_push') {
          NotificationApiService.markRead(n.backendId!);
        } else {
          ApiService.markNotificationRead(n.backendId!);
        }
      }
    }();

    await _markLocalAllRead();
  }

  // ── Local weather alerts ──────────────────────────────────────────────
  static Future<List<AppNotification>> _getLocalAlerts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_kLocalAlerts) ?? [];
    return raw.map((s) {
      try {
        return AppNotification.fromJson(jsonDecode(s) as Map<String, dynamic>);
      } catch (_) {
        return null;
      }
    }).whereType<AppNotification>().toList();
  }

  static Future<void> _saveLocalAlerts(List<AppNotification> all) async {
    final prefs = await SharedPreferences.getInstance();
    final json = all.take(_maxStored).map((n) => jsonEncode(n.toJson())).toList();
    await prefs.setStringList(_kLocalAlerts, json);
  }

  static Future<void> _markLocalAllRead() async {
    final all = await _getLocalAlerts();
    await _saveLocalAlerts(all.map((n) => n.copyWith(read: true)).toList());
  }

  /// Once-a-day rain/storm check against the field's current live weather.
  static Future<void> checkWeatherAlert(WeatherData weather) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final today = DateTime.now();
      final todayKey = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
      if (prefs.getString(_kWeatherAlertDate) == todayKey) return;

      final desc = weather.description.toLowerCase();
      final looksWet = desc.contains('rain') || desc.contains('storm') ||
          desc.contains('drizzle') || desc.contains('thunder') ||
          (weather.rainMmLastHour ?? 0) > 0;
      if (!looksWet) return;

      final all = await _getLocalAlerts();
      await _saveLocalAlerts([
        AppNotification(
          id: 'weather_${DateTime.now().microsecondsSinceEpoch}',
          type: AppNotificationType.weatherAlert,
          title: 'Rain in the forecast',
          body: 'Current conditions: ${weather.description}. Consider delaying spraying '
              'and protecting any harvested produce.',
          timestamp: DateTime.now(),
        ),
        ...all,
      ]);
      await prefs.setString(_kWeatherAlertDate, todayKey);
    } catch (_) {}
  }

  /// Convenient one-call refresh — fire from the dashboard on load /
  /// pull-to-refresh. (Backend notifications don't need a "check" step,
  /// they're just fetched live in getAll()/unreadCount() — this only
  /// handles the locally-generated weather alert.)
  static Future<void> refreshAll({WeatherData? weather}) async {
    if (weather != null) await checkWeatherAlert(weather);
  }
}