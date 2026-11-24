import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/app_env.dart';

/// Client for the CropO chatbot's SSE endpoint.
class CropOChatbotService {
  CropOChatbotService._();

  static Future<String> sendMessage({
    required String plotId,
    required String message,
    required String sessionId,
    List<Map<String, String>> history = const [],
    String language = 'en',
    String responseMode = 'normal',
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final base = AppEnv.chatbotBackendUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    final request = http.Request('POST', Uri.parse('$base/chat'));
    request.headers['Content-Type'] = 'application/json';
    request.headers['Accept'] = 'text/event-stream';
    request.body = jsonEncode({
      'plot_id': plotId,
      'message': message,
      'history': history,
      'language': language,
      'session_id': sessionId,
      'response_mode': responseMode,
    });

    final response = await request.send().timeout(timeout);
    final body = await response.stream
        .transform(utf8.decoder)
        .join()
        .timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('CropO chatbot returned HTTP ${response.statusCode}.');
    }

    // Also accept a regular JSON response in case the backend disables SSE.
    if (!body.contains('data:')) {
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map) {
          final reply = decoded['reply'] ?? decoded['message'] ??
              decoded['response'] ?? decoded['text'];
          if (reply != null) return reply.toString();
        }
      } catch (_) {
        // A plain-text response is returned below.
      }
      return body.trim();
    }

    final result = StringBuffer();
    for (final line in body.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final payload = trimmed.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      try {
        final decoded = jsonDecode(payload);
        if (decoded is Map) {
          final token = decoded['token'] ?? decoded['text'] ??
              decoded['content'] ?? decoded['delta'] ?? decoded['reply'];
          if (token != null) {
            result.write(token.toString());
            continue;
          }
        } else if (decoded is String) {
          result.write(decoded);
          continue;
        }
        result.write(payload);
      } catch (_) {
        result.write(payload);
      }
    }
    return result.toString().trim();
  }
}
