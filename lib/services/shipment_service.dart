import 'dart:convert';
import 'dart:developer' as dev;
import 'package:http/http.dart' as http;

import '../config/app_env.dart';
import 'blockchain_service.dart' show BatchVerification;

// ═══════════════════════════════════════════════════════════════════════════
//  SHIPMENT SERVICE  —  CropO Shipment Workflow (Parts A, B, C)
//
//  Covers every endpoint in the "CropO Shipment Workflow — Frontend API
//  Guide": quality-check photos (Part A), the three physical blockchain
//  events — pickup / warehouse arrival / retail release (Part B), and the
//  JWT'd farmer tracking read (C2; C1 "public verify" already lives in
//  BlockchainService.verifyBatch, unchanged).
//
//  Every POST here needs an explicit bearer token from the CALLER — these
//  actions can legitimately come from more than one role (transport,
//  warehouse, wholesaler, or in the pickup case even the farmer), and this
//  service doesn't know or guess which one is logged in. Pass whichever
//  role's token applies: ApiService.accessToken (farmer),
//  WarehouseManagerService.token, WholesalerService.token, or
//  TransportService.token.
//
//  `batch_id` accepts either "CROP-122" or plain "122" everywhere, same as
//  the existing BlockchainService.verifyBatch — never reformatted here.
// ═══════════════════════════════════════════════════════════════════════════

class ShipmentApiException implements Exception {
  final String message;
  final int? statusCode;
  const ShipmentApiException(this.message, {this.statusCode});
  @override
  String toString() => message;
}

// ── Part A models ───────────────────────────────────────────────────────

class QualityCheckImage {
  final String s3Key;
  final String url; // presigned — expires; re-GET if a thumbnail breaks
  const QualityCheckImage({required this.s3Key, required this.url});

  factory QualityCheckImage.fromJson(Map<String, dynamic> j) => QualityCheckImage(
        s3Key: j['s3_key']?.toString() ?? '',
        url: j['url']?.toString() ?? '',
      );
}

class QualityCheck {
  final int id;
  final String batchId;
  final String source; // "transport" | "warehouse"
  final int? recordedById;
  final String? expectedWarehouseDate; // YYYY-MM-DD plan date, not an actual time
  final List<QualityCheckImage> images;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const QualityCheck({
    required this.id,
    required this.batchId,
    required this.source,
    this.recordedById,
    this.expectedWarehouseDate,
    required this.images,
    this.createdAt,
    this.updatedAt,
  });

  factory QualityCheck.fromJson(Map<String, dynamic> j) => QualityCheck(
        id: (j['id'] as num?)?.toInt() ?? 0,
        batchId: j['batch_id']?.toString() ?? '',
        source: j['source']?.toString() ?? '',
        recordedById: (j['recorded_by_id'] as num?)?.toInt(),
        expectedWarehouseDate: j['expected_warehouse_date']?.toString(),
        images: ((j['quality_images'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => QualityCheckImage.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        createdAt: DateTime.tryParse(j['created_at']?.toString() ?? ''),
        updatedAt: DateTime.tryParse(j['updated_at']?.toString() ?? ''),
      );
}

/// Result of A2/A3 — saving a quality-check.
class QualityCheckSaveResult {
  final bool created; // true = first save (201), false = updated existing (200)
  final String message;
  final QualityCheck qualityCheck;
  const QualityCheckSaveResult({required this.created, required this.message, required this.qualityCheck});

  factory QualityCheckSaveResult.fromJson(Map<String, dynamic> j) => QualityCheckSaveResult(
        created: j['created'] == true,
        message: j['message']?.toString() ?? '',
        qualityCheck: QualityCheck.fromJson(
            Map<String, dynamic>.from(j['quality_check'] as Map? ?? {})),
      );
}

// ── Part B shared result model ──────────────────────────────────────────
// Pickup, warehouse-arrival, and retail-release all return this exact shape.

class ShipmentEventResult {
  final bool queued;
  final bool onChainConfirmed;
  final bool created; // false on an idempotent repeat of the same event
  final int eventId;
  final int logId;
  final String batchId;
  final String eventType; // "start_transport" | "receive_at_warehouse" | "mark_ready_for_sale"
  final int resultingStatusCode;
  final String resultingStatus;
  final String syncStatus; // "pending" | "synced" | "failed"
  final String? txHash;
  final String message;

  const ShipmentEventResult({
    required this.queued,
    required this.onChainConfirmed,
    required this.created,
    required this.eventId,
    required this.logId,
    required this.batchId,
    required this.eventType,
    required this.resultingStatusCode,
    required this.resultingStatus,
    required this.syncStatus,
    this.txHash,
    required this.message,
  });

  factory ShipmentEventResult.fromJson(Map<String, dynamic> j) => ShipmentEventResult(
        queued: j['queued'] == true,
        onChainConfirmed: j['on_chain_confirmed'] == true,
        created: j['created'] == true,
        eventId: (j['event_id'] as num?)?.toInt() ?? 0,
        logId: (j['log_id'] as num?)?.toInt() ?? 0,
        batchId: j['batch_id']?.toString() ?? '',
        eventType: j['event_type']?.toString() ?? '',
        resultingStatusCode: (j['resulting_status_code'] as num?)?.toInt() ?? 0,
        resultingStatus: j['resulting_status']?.toString() ?? '',
        syncStatus: j['sync_status']?.toString() ?? 'pending',
        txHash: j['tx_hash']?.toString(),
        message: j['message']?.toString() ?? '',
      );
}

class ShipmentService {
  ShipmentService._();

  static String get _base => AppEnv.apiBaseUrl;

  static Map<String, String> _authHeaders(String? bearerToken) => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (bearerToken != null && bearerToken.isNotEmpty) 'Authorization': 'Bearer $bearerToken',
        if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io'))
          'ngrok-skip-browser-warning': 'true',
      };

  /// Every error shape documented across Part A/B is the same:
  /// {"success": false, "error": "..."} — plus the plain-text/HTML body
  /// FastAPI-style frameworks sometimes return for a raw 401/403/503
  /// that never reaches application code. This tries the documented shape
  /// first and only falls back to a generic HTTP-code message.
  static Never _throwForResponse(http.Response r, {String? fallbackContext}) {
    String? errorMsg;
    try {
      final body = jsonDecode(r.body);
      if (body is Map && body['error'] is String) errorMsg = body['error'] as String;
    } catch (_) {
      // not JSON -- fall through
    }
    if (errorMsg != null && errorMsg.isNotEmpty) {
      throw ShipmentApiException(errorMsg, statusCode: r.statusCode);
    }
    final context = fallbackContext != null ? ' ($fallbackContext)' : '';
    switch (r.statusCode) {
      case 401:
        throw const ShipmentApiException('You need to log in again.', statusCode: 401);
      case 403:
        throw const ShipmentApiException(
            "You don't have access to do this — wrong role, or this batch isn't assigned to you.",
            statusCode: 403);
      case 404:
        throw const ShipmentApiException('Batch or booking not found.', statusCode: 404);
      case 409:
        throw const ShipmentApiException(
            'This event was already recorded with different details — it cannot be changed this way.',
            statusCode: 409);
      case 503:
        throw const ShipmentApiException(
            'The photo upload service is temporarily unavailable. Try again shortly.', statusCode: 503);
      default:
        throw ShipmentApiException(
            'Something went wrong$context (HTTP ${r.statusCode}).', statusCode: r.statusCode);
    }
  }

  static Future<http.Response> _get(String path, String? bearerToken) async {
    try {
      return await http
          .get(Uri.parse('$_base$path'), headers: _authHeaders(bearerToken))
          .timeout(const Duration(seconds: 25));
    } catch (e) {
      dev.log('◄ SHIPMENT GET $path failed: $e');
      throw const ShipmentApiException('Could not reach the server. Check your connection.');
    }
  }

  static Future<http.Response> _post(String path, String? bearerToken, Map<String, dynamic> body) async {
    try {
      dev.log('► SHIPMENT POST $path body=${jsonEncode(body)}');
      final r = await http
          .post(Uri.parse('$_base$path'),
              headers: _authHeaders(bearerToken), body: jsonEncode(body))
          .timeout(const Duration(seconds: 30));
      dev.log('◄ SHIPMENT POST $path -> ${r.statusCode} ${r.body}');
      return r;
    } catch (e) {
      if (e is ShipmentApiException) rethrow;
      dev.log('◄ SHIPMENT POST $path failed: $e');
      throw const ShipmentApiException('Could not reach the server. Check your connection.');
    }
  }

  // ── Part A ───────────────────────────────────────────────────────────

  /// A2/A3 — POST /api/farmers/blockchain/shipments/quality-check/
  /// Pass [bookingId] for a transport-side save (source becomes
  /// "transport"), or [batchId] for a warehouse-side save (source becomes
  /// "warehouse") — per the spec, these are how the two sources are
  /// distinguished; at least one of the two must be given.
  static Future<QualityCheckSaveResult> saveQualityCheck({
    required String? bearerToken,
    int? bookingId,
    String? batchId,
    required List<String> qualityImageS3Keys,
    required String expectedWarehouseDate, // YYYY-MM-DD
  }) async {
    if (bookingId == null && (batchId == null || batchId.trim().isEmpty)) {
      throw const ShipmentApiException('Either a booking or a batch ID is required.');
    }
    if (qualityImageS3Keys.isEmpty) {
      throw const ShipmentApiException('Add at least one photo.');
    }
    final r = await _post(
      '/api/farmers/blockchain/shipments/quality-check/',
      bearerToken,
      {
        if (bookingId != null) 'booking_id': bookingId,
        if (batchId != null && batchId.trim().isNotEmpty) 'batch_id': batchId.trim(),
        'quality_images': qualityImageS3Keys,
        'expected_warehouse_date': expectedWarehouseDate,
      },
    );
    if (r.statusCode == 200 || r.statusCode == 201) {
      return QualityCheckSaveResult.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
    }
    _throwForResponse(r, fallbackContext: 'saving quality check');
  }

  /// A4 — GET /api/farmers/blockchain/shipments/quality-check/{batch_id}/
  /// Farmer, transport provider, and assigned warehouse can call this.
  static Future<List<QualityCheck>> getQualityChecks({
    required String batchId,
    required String? bearerToken,
  }) async {
    final trimmed = batchId.trim();
    if (trimmed.isEmpty) throw const ShipmentApiException('Enter a batch ID.');
    final r = await _get('/api/farmers/blockchain/shipments/quality-check/$trimmed/', bearerToken);
    if (r.statusCode == 200) {
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      return ((body['quality_checks'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => QualityCheck.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    _throwForResponse(r, fallbackContext: 'loading quality photos');
  }

  // ── Part B ───────────────────────────────────────────────────────────

  /// B1 — POST /api/farmers/blockchain/shipments/pickup/
  /// [newBatchStatus] must be 2 (to warehouse; current status must be 1 or
  /// 2) or 6 (to buyer; current status must be 5 or 6) — these are the
  /// only two values the backend accepts here.
  static Future<ShipmentEventResult> recordPickup({
    required String? bearerToken,
    required String batchId,
    required String transporterWallet,
    required String vehicleNumber,
    double? initialTemperatureC,
    required DateTime pickedUpAt,
    required int newBatchStatus, // 2 or 6
  }) async {
    if (newBatchStatus != 2 && newBatchStatus != 6) {
      throw const ShipmentApiException('new_batch_status must be 2 (to warehouse) or 6 (to buyer).');
    }
    final r = await _post(
      '/api/farmers/blockchain/shipments/pickup/',
      bearerToken,
      {
        'batch_id': batchId.trim(),
        'transport_data': {
          'transporter_wallet': transporterWallet.trim(),
          'vehicle_number': vehicleNumber.trim(),
          if (initialTemperatureC != null) 'initial_temperature_c': initialTemperatureC,
        },
        'picked_up_at': pickedUpAt.toUtc().millisecondsSinceEpoch ~/ 1000,
        'new_batch_status': newBatchStatus,
      },
    );
    if (r.statusCode == 200 || r.statusCode == 201) {
      return ShipmentEventResult.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
    }
    _throwForResponse(r, fallbackContext: 'recording pickup');
  }

  /// B2 — POST /api/farmers/blockchain/shipments/warehouse-arrival/
  /// Caller must be the assigned warehouse; [warehouseId] must match it.
  static Future<ShipmentEventResult> recordWarehouseArrival({
    required String? bearerToken,
    required String batchId,
    required int warehouseId,
    required String qualityGrade,
    double? receivedQuantityKg,
    required DateTime arrivedAt,
  }) async {
    final r = await _post(
      '/api/farmers/blockchain/shipments/warehouse-arrival/',
      bearerToken,
      {
        'batch_id': batchId.trim(),
        'warehouse_id': warehouseId,
        'update_data': {
          'quality_grade': qualityGrade.trim(),
          if (receivedQuantityKg != null) 'received_quantity_kg': receivedQuantityKg,
        },
        'arrived_at': arrivedAt.toUtc().millisecondsSinceEpoch ~/ 1000,
      },
    );
    if (r.statusCode == 200 || r.statusCode == 201) {
      return ShipmentEventResult.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
    }
    _throwForResponse(r, fallbackContext: 'recording warehouse arrival');
  }

  /// B3 — POST /api/farmers/blockchain/shipments/retail-release/
  /// Current status must be 7 (Delivered). Does NOT transfer ownership or
  /// take payment — purely marks the batch ready for sale.
  static Future<ShipmentEventResult> recordRetailRelease({
    required String? bearerToken,
    required String batchId,
    required String storeId,
    required String storeName,
    required String retailerWallet,
    required DateTime readyForSaleAt,
  }) async {
    final r = await _post(
      '/api/farmers/blockchain/shipments/retail-release/',
      bearerToken,
      {
        'batch_id': batchId.trim(),
        'store_id': storeId.trim(),
        'retail_data': {
          'store_name': storeName.trim(),
          'retailer_wallet': retailerWallet.trim(),
        },
        'ready_for_sale_at': readyForSaleAt.toUtc().millisecondsSinceEpoch ~/ 1000,
      },
    );
    if (r.statusCode == 200 || r.statusCode == 201) {
      return ShipmentEventResult.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
    }
    _throwForResponse(r, fallbackContext: 'recording retail release');
  }

  // ── Part C2 ──────────────────────────────────────────────────────────

  /// GET /api/farmers/blockchain/tracking/{batch_id}/ — JWT + blockchain
  /// entitlement required. "Same JSON as verify-batch", so this reuses
  /// BatchVerification.fromJson rather than a separate model. Returns
  /// a ShipmentApiException(statusCode: 403) if the feature is locked —
  /// callers should treat that the same way other requireFeature() gates
  /// in this app do (show the paywall/upgrade prompt, not a plain error).
  static Future<BatchVerification> farmerTracking({
    required String batchId,
    required String? bearerToken,
  }) async {
    final trimmed = batchId.trim();
    if (trimmed.isEmpty) throw const ShipmentApiException('Enter a batch ID to track.');
    final r = await _get('/api/farmers/blockchain/tracking/$trimmed/', bearerToken);
    if (r.statusCode == 200) {
      return BatchVerification.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
    }
    _throwForResponse(r, fallbackContext: 'loading tracking');
  }
}
