import 'dart:convert';
import 'dart:developer' as dev;
import 'package:http/http.dart' as http;
import '../config/app_env.dart';
import 'satellite_imagery_service.dart';
import 'tree_detection_service.dart' show DetectedTree;

// ═══════════════════════════════════════════════════════════════════════════
//  GEMINI SATELLITE SCAN SERVICE
//
//  Sends the stitched satellite image to Gemini vision and asks it to
//  point out trees and any well/pond/water body it can actually see —
//  something the plain green-blob heuristic in TreeDetectionService
//  fundamentally cannot do (a well/pond doesn't have a distinct color
//  signature the way live vegetation does; a real vision model can
//  recognize the shape/context instead).
//
//  This is an additional, optional detection pass — used when a Gemini
//  API key is configured, and always shown to the farmer as "detected —
//  review before confirming" like the heuristic's output, never
//  auto-placed silently. If it's unavailable (no key, network failure,
//  or a reply Gemini didn't format as asked), the caller falls back to
//  the offline heuristic for trees and leaves wells manual, exactly as
//  before this scan existed.
// ═══════════════════════════════════════════════════════════════════════════

class GeminiWellCandidate {
  final double lat;
  final double lng;
  final double confidence;
  const GeminiWellCandidate({required this.lat, required this.lng, required this.confidence});
}

class GeminiSatelliteScanResult {
  final List<DetectedTree> trees;
  final List<GeminiWellCandidate> wells;
  const GeminiSatelliteScanResult({required this.trees, required this.wells});
}

class GeminiSatelliteScanService {
  /// Returns null if no API key is configured, the call fails, or the
  /// reply couldn't be parsed — callers should treat that as "fall back
  /// to the offline heuristic", not as "field has no trees/wells".
  static Future<GeminiSatelliteScanResult?> scan(StitchedImagery imagery) async {
    final apiKey = AppEnv.geminiApiKey;
    if (apiKey.isEmpty) return null;

    try {
      final b64 = base64Encode(imagery.pngBytes);
      final url = Uri.parse(AppEnv.geminiGenerateContentUrl());
      final resp = await http.post(url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [{'parts': [
            {'inline_data': {'mime_type': 'image/png', 'data': b64}},
            {'text':
              'This is a satellite/aerial image of a farm field. Identify two kinds of features, '
              'purely from what is visually distinguishable in the image:\n'
              '1. Individual trees — scattered tree canopies, usually along field boundaries/bunds, '
              'distinct from the planted crop rows themselves. Do NOT mark the crop rows as trees.\n'
              '2. Wells, ponds, or other visible water bodies — look for dark circular/irregular '
              'water-filled shapes, cisterns, or well structures.\n\n'
              'For each feature, give its position as a fraction of image width/height (x,y both '
              'from 0.0 at top-left to 1.0 at bottom-right). For trees, also estimate canopy size '
              'as "small", "medium", or "large" relative to what you see in this image.\n\n'
              'Respond with ONLY a valid JSON object — no markdown, no backticks, no extra text. '
              'Use this exact structure: '
              '{"trees":[{"x":0.0,"y":0.0,"size":"small|medium|large"}],'
              '"wells":[{"x":0.0,"y":0.0}]}\n'
              'If you see none of a kind, use an empty array for it. Do not invent features that '
              'are not actually visible.'},
          ]}],
          'generationConfig': {
            'maxOutputTokens': 4096,
            'temperature': 0.1,
            'thinkingConfig': {'thinkingBudget': 0},
            'responseMimeType': 'application/json',
          },
        }),
      ).timeout(const Duration(seconds: 45));

      if (resp.statusCode != 200) {
        dev.log('GeminiSatelliteScanService: HTTP ${resp.statusCode}: ${resp.body}');
        return null;
      }

      final j = jsonDecode(resp.body) as Map<String, dynamic>;
      final candidates = j['candidates'] as List?;
      final firstCandidate = (candidates != null && candidates.isNotEmpty) ? candidates.first as Map? : null;
      final parts = (firstCandidate?['content'] as Map?)?['parts'] as List? ?? [];
      String? text;
      for (final p in parts) {
        final t = (p as Map?)?['text'] as String?;
        if (t != null && t.trim().isNotEmpty) { text = t; break; }
      }
      if (text == null) return null;

      final cleaned = text.trim()
          .replaceAll(RegExp(r'^```(json)?', multiLine: true), '')
          .replaceAll('```', '').trim();
      final parsed = jsonDecode(cleaned) as Map<String, dynamic>;

      final treesJson = parsed['trees'] as List? ?? [];
      final wellsJson = parsed['wells'] as List? ?? [];

      const sizeToRadiusM = {'small': 1.5, 'medium': 3.0, 'large': 5.0};

      final trees = <DetectedTree>[];
      for (final t in treesJson) {
        if (t is! Map) continue;
        final fx = (t['x'] as num?)?.toDouble();
        final fy = (t['y'] as num?)?.toDouble();
        if (fx == null || fy == null) continue;
        final sizeLabel = t['size']?.toString().toLowerCase();
        final radiusM = sizeToRadiusM[sizeLabel] ?? 3.0;
        final geo = imagery.pixelToLatLng(
            fx.clamp(0.0, 1.0) * imagery.width, fy.clamp(0.0, 1.0) * imagery.height);
        trees.add(DetectedTree(lat: geo.lat, lng: geo.lng, confidence: 0.75, radiusM: radiusM));
      }

      final wells = <GeminiWellCandidate>[];
      for (final w in wellsJson) {
        if (w is! Map) continue;
        final fx = (w['x'] as num?)?.toDouble();
        final fy = (w['y'] as num?)?.toDouble();
        if (fx == null || fy == null) continue;
        final geo = imagery.pixelToLatLng(
            fx.clamp(0.0, 1.0) * imagery.width, fy.clamp(0.0, 1.0) * imagery.height);
        wells.add(GeminiWellCandidate(lat: geo.lat, lng: geo.lng, confidence: 0.7));
      }

      dev.log('GeminiSatelliteScanService: found ${trees.length} trees, ${wells.length} wells');
      return GeminiSatelliteScanResult(trees: trees, wells: wells);
    } catch (e) {
      dev.log('GeminiSatelliteScanService: exception: $e');
      return null;
    }
  }
}
