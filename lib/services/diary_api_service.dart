import 'dart:convert';
import 'package:http/http.dart' as http;

import '../config/app_env.dart';
import 'api_service.dart';
import 'diary_service.dart';

/// Farmer JWT diary API. Server is source of truth for planned tasks.
class DiaryApiException implements Exception {
  final String message;
  final int? statusCode;
  const DiaryApiException(this.message, {this.statusCode});
  @override
  String toString() => message;
}

class DiaryApiService {
  DiaryApiService._();

  static String get _base => '${AppEnv.apiBaseUrl}/api/diary/entries';

  static Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        ...AppEnv.farmerApiAuthHeaders(farmerJwt: ApiService.accessToken),
        if (AppEnv.apiBaseUrl.contains('ngrok-free.dev') ||
            AppEnv.apiBaseUrl.contains('ngrok.io'))
          'ngrok-skip-browser-warning': 'true',
      };

  static String calendarDate(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  /// Naive wall-clock as IST offset — matches the diary form (date + TimeOfDay).
  static String timestampIst(DateTime ts) {
    final y = ts.year.toString().padLeft(4, '0');
    final m = ts.month.toString().padLeft(2, '0');
    final d = ts.day.toString().padLeft(2, '0');
    final h = ts.hour.toString().padLeft(2, '0');
    final min = ts.minute.toString().padLeft(2, '0');
    return '$y-$m-${d}T$h:$min:00+05:30';
  }

  static Future<List<DiaryEntry>> fetchByDate(DateTime day, {String? plot}) async {
    final q = <String, String>{'date': calendarDate(day)};
    final p = plot?.trim() ?? '';
    if (p.isNotEmpty) q['plot'] = p;
    return _getList(q);
  }

  static Future<List<DiaryEntry>> fetchRange(DateTime start, DateTime end,
      {String? plot}) async {
    final q = <String, String>{
      'start': calendarDate(start),
      'end': calendarDate(end),
    };
    final p = plot?.trim() ?? '';
    if (p.isNotEmpty) q['plot'] = p;
    return _getList(q);
  }

  static Future<List<DiaryEntry>> _getList(Map<String, String> query) async {
    final uri = Uri.parse('$_base/').replace(queryParameters: query);
    final r = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 20));
    _throwIfAuth(r.statusCode);
    if (r.statusCode != 200) {
      throw DiaryApiException('Could not load diary.', statusCode: r.statusCode);
    }
    final rows = _arrayFrom(r.body);
    return rows
        .whereType<Map>()
        .map((e) => DiaryEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  static Future<DiaryEntry> create({
    required DateTime timestamp,
    required DiaryCategory category,
    required String title,
    String detail = '',
    num? value,
    String? unit,
    String? plot,
    bool manual = true,
  }) async {
    final body = <String, dynamic>{
      'timestamp': timestampIst(timestamp),
      'category': category.storageKey,
      'title': title,
      'detail': detail,
      'manual': manual,
      if (value != null) 'value': value,
      if (unit != null && unit.isNotEmpty) 'unit': unit,
      if (plot != null && plot.trim().isNotEmpty) 'plot': plot.trim(),
    };
    final r = await http
        .post(Uri.parse('$_base/'), headers: _headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 20));
    _throwIfAuth(r.statusCode);
    if (r.statusCode != 200 && r.statusCode != 201) {
      throw DiaryApiException(
        _messageFrom(r.body) ?? 'Could not save diary entry.',
        statusCode: r.statusCode,
      );
    }
    final decoded = jsonDecode(r.body);
    final map = decoded is Map
        ? Map<String, dynamic>.from(decoded['data'] is Map
            ? decoded['data'] as Map
            : decoded)
        : <String, dynamic>{};
    if (map.isEmpty) {
      throw const DiaryApiException('Could not save diary entry.');
    }
    return DiaryEntry.fromJson(map);
  }

  static Future<DiaryEntry> patch(String id, Map<String, dynamic> fields) async {
    final r = await http
        .patch(Uri.parse('$_base/$id/'), headers: _headers, body: jsonEncode(fields))
        .timeout(const Duration(seconds: 20));
    _throwIfAuth(r.statusCode);
    if (r.statusCode != 200) {
      throw DiaryApiException(
        _messageFrom(r.body) ?? 'Could not update diary entry.',
        statusCode: r.statusCode,
      );
    }
    final decoded = jsonDecode(r.body);
    final map = decoded is Map
        ? Map<String, dynamic>.from(decoded['data'] is Map
            ? decoded['data'] as Map
            : decoded)
        : <String, dynamic>{};
    return DiaryEntry.fromJson(map);
  }

  static Future<void> delete(String id) async {
    final r = await http
        .delete(Uri.parse('$_base/$id/'), headers: _headers)
        .timeout(const Duration(seconds: 20));
    _throwIfAuth(r.statusCode);
    if (r.statusCode != 200 && r.statusCode != 204) {
      throw DiaryApiException(
        _messageFrom(r.body) ?? 'Could not delete diary entry.',
        statusCode: r.statusCode,
      );
    }
  }

  static void _throwIfAuth(int code) {
    if (code == 401) {
      throw const DiaryApiException('Please sign in again.', statusCode: 401);
    }
    if (code == 403) {
      throw const DiaryApiException('Diary is only available on farmer accounts.',
          statusCode: 403);
    }
  }

  static List<dynamic> _arrayFrom(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded;
      if (decoded is Map) {
        final inner = decoded['data'] ?? decoded['results'] ?? decoded['entries'];
        if (inner is List) return inner;
      }
    } catch (_) {}
    return const [];
  }

  static String? _messageFrom(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final m = decoded['message'] ?? decoded['detail'] ?? decoded['error'];
        if (m is String && m.trim().isNotEmpty) return m.trim();
      }
    } catch (_) {}
    return null;
  }
}
