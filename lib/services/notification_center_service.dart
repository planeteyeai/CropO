import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'weather_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  NOTIFICATION CENTER SERVICE
//  Manages in-app notifications (weather alerts, system messages, etc.)
//  and tracks read/unread counts locally.
// ═══════════════════════════════════════════════════════════════════════════

enum NotifCategory { weather, market, pest, soil, system }

class AppNotification {
  final String id;
  final String title;
  final String body;
  final NotifCategory category;
  final DateTime timestamp;
  bool isRead;

  AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.category,
    required this.timestamp,
    this.isRead = false,
  });

  Map<String, dynamic> toJson() => {
        'id':        id,
        'title':     title,
        'body':      body,
        'category':  category.name,
        'timestamp': timestamp.toIso8601String(),
        'isRead':    isRead,
      };

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
        id:        j['id'] as String,
        title:     j['title'] as String,
        body:      j['body'] as String,
        category:  NotifCategory.values.firstWhere(
            (e) => e.name == j['category'],
            orElse: () => NotifCategory.system),
        timestamp: DateTime.parse(j['timestamp'] as String),
        isRead:    j['isRead'] as bool? ?? false,
      );
}

class NotificationCenterService {
  static const _kNotifs  = 'notif_center_v1';
  static const _maxItems = 50;

  // ── Refresh notifications based on latest weather data ─────────────
  static Future<void> refreshAll({WeatherData? weather}) async {
    if (weather == null) return;
    final all = await getAll();

    // Dedupe by date — only add one weather alert per calendar day
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final alreadyHasToday = all.any((n) =>
        n.category == NotifCategory.weather &&
        n.timestamp.toIso8601String().startsWith(today));
    if (alreadyHasToday) return;

    // Generate a weather alert if conditions are notable
    String? alertTitle;
    String? alertBody;

    if (weather.tempC >= 40) {
      alertTitle = 'Extreme Heat Warning';
      alertBody  = 'Temperature is ${weather.tempC.toStringAsFixed(0)}°C — protect crops from heat stress.';
    } else if (weather.tempC <= 5) {
      alertTitle = 'Cold Wave Alert';
      alertBody  = 'Temperature dropped to ${weather.tempC.toStringAsFixed(0)}°C — risk of frost damage.';
    } else if (weather.humidity >= 90) {
      alertTitle = 'High Humidity Alert';
      alertBody  = 'Humidity at ${weather.humidity}% — high risk of fungal disease.';
    } else if (weather.windSpeedMs >= 10) {
      alertTitle = 'Strong Wind Advisory';
      alertBody  = 'Wind speed ${weather.windSpeedMs.toStringAsFixed(1)} m/s — secure loose structures.';
    }

    if (alertTitle != null) {
      await _add(AppNotification(
        id:        'weather_${DateTime.now().millisecondsSinceEpoch}',
        title:     alertTitle,
        body:      alertBody!,
        category:  NotifCategory.weather,
        timestamp: DateTime.now(),
      ));
    }
  }

  /// Returns count of unread notifications.
  static Future<int> unreadCount() async {
    final all = await getAll();
    return all.where((n) => !n.isRead).length;
  }

  /// Returns all stored notifications, newest first.
  static Future<List<AppNotification>> getAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_kNotifs) ?? [];
    final list = raw.map((s) {
      try {
        return AppNotification.fromJson(jsonDecode(s) as Map<String, dynamic>);
      } catch (_) {
        return null;
      }
    }).whereType<AppNotification>().toList();
    list.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return list;
  }

  /// Mark all notifications as read.
  static Future<void> markAllRead() async {
    final all = await getAll();
    for (final n in all) {
      n.isRead = true;
    }
    await _saveAll(all);
  }

  /// Mark a single notification as read by id.
  static Future<void> markRead(String id) async {
    final all = await getAll();
    for (final n in all) {
      if (n.id == id) n.isRead = true;
    }
    await _saveAll(all);
  }

  static Future<void> _add(AppNotification notif) async {
    final all = await getAll();
    final updated = [notif, ...all].take(_maxItems).toList();
    await _saveAll(updated);
  }

  static Future<void> _saveAll(List<AppNotification> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        _kNotifs, list.map((n) => jsonEncode(n.toJson())).toList());
  }

  static Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kNotifs);
  }
}
