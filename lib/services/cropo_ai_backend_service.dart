import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../config/app_env.dart';

/// Client for Gemini-backed AI features on **https://api.crop-o.com**.
///
/// Keeps the Flutter app free of `GEMINI_API_KEY`. Text AskO chat stays on
/// Railway ([AppEnv.chatbotBackendUrl]); only vision / TTS / yield quality
/// use this host (same as plant-health + fruit YOLO).
class CropOAiBackendService {
  CropOAiBackendService._();

  static String get _base =>
      AppEnv.plantHealthApiUrl.trim().replaceFirst(RegExp(r'/+$'), '');

  /// Optional yield/quality pass after fruit count (CROPO CAM checkbox).
  ///
  /// `POST /yield/analyze` multipart:
  /// - `file` (required)
  /// - `fruit` / `crop` (display name, e.g. "Mango")
  /// - `language` (ISO code or English name)
  ///
  /// Response JSON (flat or under `analysis`):
  /// ```json
  /// {
  ///   "avgFruitWeightGrams": 120,
  ///   "typicalYieldPerPlantKg": 40,
  ///   "typicalPlantsPerAcre": 80,
  ///   "quality": "Good",
  ///   "qualityNote": "..."
  /// }
  /// ```
  static Future<Map<String, dynamic>?> analyzeYield({
    required Uint8List bytes,
    required String mime,
    required String fruit,
    String language = 'en',
  }) async {
    final uri = Uri.parse('$_base/yield/analyze');
    final ext = mime.contains('png') ? 'image.png' : 'image.jpg';
    http.Response? res;
    for (var attempt = 0; attempt < 2; attempt++) {
      final req = http.MultipartRequest('POST', uri)
        ..files.add(http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: ext,
          contentType: MediaType.parse(mime),
        ))
        ..fields['fruit'] = fruit
        ..fields['crop'] = fruit
        ..fields['language'] = language;
      final streamed = await req.send().timeout(const Duration(seconds: 45));
      res = await http.Response.fromStream(streamed);
      if (res.statusCode == 502 && attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        continue;
      }
      break;
    }
    if (res == null || res.statusCode != 200) return null;
    return _mapFromBody(res.bodyBytes);
  }

  /// AskO image messages — vision on api.crop-o.com (Railway `/chat` has no image).
  ///
  /// `POST /asko/vision` multipart:
  /// - `file` (required)
  /// - `message` (optional caption)
  /// - `language`, `crop`, `plot_id`
  /// - `farm_context`, `fertilizer_context` (plain text for the server prompt)
  ///
  /// Response: `{ "reply": "..." }` (also accepts `message` / `response` / `text`).
  static Future<String?> askoVision({
    required Uint8List bytes,
    required String mime,
    required String message,
    required String language,
    String crop = '',
    String plotId = '',
    String farmContext = '',
    String fertilizerContext = '',
  }) async {
    final uri = Uri.parse('$_base/asko/vision');
    final ext = mime.contains('png') ? 'image.png' : 'image.jpg';
    http.Response? res;
    for (var attempt = 0; attempt < 2; attempt++) {
      final req = http.MultipartRequest('POST', uri)
        ..files.add(http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: ext,
          contentType: MediaType.parse(mime),
        ))
        ..fields['message'] = message
        ..fields['language'] = language
        ..fields['crop'] = crop
        ..fields['plot_id'] = plotId
        ..fields['farm_context'] = farmContext
        ..fields['fertilizer_context'] = fertilizerContext;
      final streamed = await req.send().timeout(const Duration(seconds: 90));
      res = await http.Response.fromStream(streamed);
      if (res.statusCode == 502 && attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        continue;
      }
      break;
    }
    if (res == null || res.statusCode != 200) return null;
    final map = _mapFromBody(res.bodyBytes);
    if (map == null) {
      final plain = utf8.decode(res.bodyBytes, allowMalformed: true).trim();
      return plain.isEmpty ? null : plain;
    }
    final reply = map['reply'] ??
        map['message'] ??
        map['response'] ??
        map['text'] ??
        map['analysis'];
    if (reply is String && reply.trim().isNotEmpty) return reply.trim();
    return null;
  }

  /// Server-side TTS (Gemini / Sarvam / etc. stay on the backend).
  ///
  /// `POST /tts` JSON: `{ "text", "language", "voice"? }`
  /// Response: `{ "audio_base64": "...", "mime_type": "audio/wav" }`
  /// or raw audio bytes with an audio Content-Type.
  static Future<({Uint8List bytes, String mime})?> synthesizeSpeech({
    required String text,
    required String language,
    String? voice,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.parse('$_base/tts');
    final payload = <String, dynamic>{
      'text': trimmed.length > 1500 ? trimmed.substring(0, 1500) : trimmed,
      'language': language,
      if (voice != null && voice.isNotEmpty) 'voice': voice,
    };
    http.Response? res;
    for (var attempt = 0; attempt < 2; attempt++) {
      res = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json, audio/*, */*',
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode == 502 && attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        continue;
      }
      break;
    }
    if (res == null || res.statusCode != 200) return null;

    final contentType = (res.headers['content-type'] ?? '').toLowerCase();
    if (contentType.contains('audio/')) {
      return (bytes: res.bodyBytes, mime: contentType.split(';').first.trim());
    }

    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final b64 = map['audio_base64'] ??
          map['audio'] ??
          map['data'] ??
          (map['audios'] is List && (map['audios'] as List).isNotEmpty
              ? (map['audios'] as List).first
              : null);
      if (b64 is! String || b64.isEmpty) return null;
      final bytes = base64Decode(b64);
      final mime = (map['mime_type'] ?? map['content_type'] ?? 'audio/wav')
          .toString();
      return (bytes: bytes, mime: mime);
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? _mapFromBody(List<int> bodyBytes) {
    try {
      final text = utf8.decode(bodyBytes, allowMalformed: true);
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      final raw = Map<String, dynamic>.from(decoded);
      final nested = raw['analysis'];
      if (nested is Map) {
        return {
          ...raw,
          ...Map<String, dynamic>.from(nested),
        };
      }
      return raw;
    } catch (_) {
      return null;
    }
  }
}
