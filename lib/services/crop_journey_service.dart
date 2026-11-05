import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/app_env.dart';
import 'api_service.dart'
    show
        ApiService,
        WarehouseManagerService,
        TransportService,
        WholesalerService;

/// Database-backed crop journey API. These routes are the frontend contract
/// requested for the new workflow; the backend must expose matching routes.
class CropJourneyService {
  CropJourneyService._();
  static String get _base => AppEnv.apiBaseUrl;

  static String? _token({required bool warehouse}) =>
      warehouse ? WarehouseManagerService.token : ApiService.accessToken;

  static Map<String, String> _headers({required bool warehouse}) => {
        'Accept': 'application/json',
        if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io'))
          'ngrok-skip-browser-warning': 'true',
        if ((_token(warehouse: warehouse) ?? '').isNotEmpty)
          'Authorization': 'Bearer ${_token(warehouse: warehouse)}',
      };

  static Map<String, String> _jsonHeaders({required bool warehouse}) => {
        ..._headers(warehouse: warehouse),
        'Content-Type': 'application/json',
      };

  static dynamic _decode(http.Response r) {
    dynamic body;
    try {
      body = r.body.trim().isEmpty ? <String, dynamic>{} : jsonDecode(r.body);
    } catch (_) {
      body = null;
    }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      String message = 'Request failed (HTTP ${r.statusCode}).';
      final backendMessage = body is Map
          ? (body['error'] ?? body['message'] ?? body['detail'])
                ?.toString()
                .trim()
          : null;
      if (backendMessage != null && backendMessage.isNotEmpty) {
        message = backendMessage;
      } else if (r.statusCode == 404) {
        message = 'Crop journey tracking is not available yet. Please try again later.';
      } else if (r.statusCode == 403) {
        message = 'Your account is not authorized to access this crop journey.';
      } else if (r.statusCode == 401) {
        message = 'Your session has expired. Please log in again.';
      }
      throw Exception(message);
    }
    if (body == null)
      throw Exception('The server returned an invalid response.');
    return body;
  }

  static List<Map<String, dynamic>> _list(dynamic body) {
    if (body is List)
      return body
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    if (body is Map) {
      // Prefer the backend's canonical envelope; support older DRF responses.
      for (final key in [
        'data',
        'results',
        'batches',
        'farmers',
        'relationships',
        'items'
      ]) {
        final value = body[key];
        if (value is List)
          return value
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        if (value is Map) {
          for (final nested in ['data', 'results', 'items', 'batches']) {
            if (value[nested] is List)
              return (value[nested] as List)
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList();
          }
        }
      }
    }
    return [];
  }

  static Map<String, dynamic> _map(dynamic body) {
    if (body is Map) {
      for (final key in [
        'data',
        'batch',
        'journey',
        'shipment',
        'inspection',
        'result'
      ]) {
        if (body[key] is Map)
          return Map<String, dynamic>.from(body[key] as Map);
      }
      return Map<String, dynamic>.from(body);
    }
    return {};
  }

  /// Journey responses commonly return `{batch: ..., events: [...]}` inside
  /// `data`. Keep the envelope's timeline alongside the batch; `_map` is for
  /// single-resource responses and would otherwise unwrap `batch` and drop
  /// the sibling events.
  static Map<String, dynamic> _journeyMap(dynamic body) {
    if (body is! Map) return {};
    final outer = Map<String, dynamic>.from(body);
    final data = outer['data'];
    final result = data is Map
        ? Map<String, dynamic>.from(data)
        : Map<String, dynamic>.from(outer);

    // Some backend versions place the timeline next to `data` instead of
    // inside it. Preserve those keys when unwrapping the response envelope.
    if (data is Map) {
      for (final entry in outer.entries) {
        if (entry.key != 'data') result.putIfAbsent(entry.key, () => entry.value);
      }
    }

    // Also support `{journey: {batch: ...}, events: [...]}` responses.
    final journey = result['journey'];
    if (journey is Map) {
      final flattened = Map<String, dynamic>.from(journey);
      for (final entry in result.entries) {
        if (entry.key != 'journey') {
          flattened.putIfAbsent(entry.key, () => entry.value);
        }
      }
      return flattened;
    }
    return result;
  }

  static String? batchId(Map<String, dynamic> batch) {
    final returnedId = batch['batch_id']?.toString().trim();
    if (returnedId != null && returnedId.isNotEmpty) return returnedId;
    final cropId = batch['crop_id'];
    if (cropId == null || cropId.toString().trim().isEmpty) return null;
    final value = cropId.toString().trim();
    return value.startsWith('CROP-') ? value : 'CROP-$value';
  }

  static Future<List<Map<String, dynamic>>> farmerBatches() async {
    final r = await http
        .get(Uri.parse('$_base/api/farmers/crop-batches/'),
            headers: _headers(warehouse: false))
        .timeout(const Duration(seconds: 25));
    return _list(_decode(r));
  }

  static Future<Map<String, dynamic>> farmerJourney(String batchId) async {
    final id = Uri.encodeComponent(batchId);
    final r = await http
        .get(Uri.parse('$_base/api/farmers/crop-batches/$id/journey/'),
            headers: _headers(warehouse: false))
        .timeout(const Duration(seconds: 25));
    return _journeyMap(_decode(r));
  }

  static Future<List<Map<String, dynamic>>> warehouseRelationships() async {
    await WarehouseManagerService.ensureFreshToken();
    final r = await http
        .get(Uri.parse('$_base/api/farmers/warehouse/manage/?page_size=100'),
            headers: _headers(warehouse: true))
        .timeout(const Duration(seconds: 25));
    final rows = _list(_decode(r));

    // The backend guide returns one farmer per result with nested `relationships`.
    // Flatten each accepted booking into the row shape used by Manage Warehouse,
    // while preserving the farmer and the batch summaries from that relationship.
    final flattened = <Map<String, dynamic>>[];
    for (final row in rows) {
      final nested = row['relationships'];
      if (nested is List && nested.isNotEmpty) {
        for (final value in nested.whereType<Map>()) {
          final relationship = Map<String, dynamic>.from(value);
          final farmerId = row['farmer_id'] ?? row['id'];
          final farmerName = row['farmer_name'] ??
              row['full_name'] ??
              '${row['first_name'] ?? ''} ${row['last_name'] ?? ''}'.trim();
          relationship.putIfAbsent('farmer_id', () => farmerId);
          relationship.putIfAbsent('farmer_name', () => farmerName);
          relationship.putIfAbsent('farmer_phone', () => row['phone_number']);
          relationship.putIfAbsent('farmer_village', () => row['village']);
          relationship.putIfAbsent('farmer_district', () => row['district']);
          relationship.putIfAbsent(
              'batches',
              () =>
                  relationship['batch_summaries'] ??
                  row['batches'] ??
                  const []);
          relationship.putIfAbsent('last_update', () => row['last_update']);
          flattened.add(relationship);
        }
      } else {
        // Also support a flat relationship list from compatible backend versions.
        flattened.add(row);
      }
    }
    return flattened;
  }

  static Future<List<Map<String, dynamic>>> relationshipBatches(
      Object relationshipId) async {
    await WarehouseManagerService.ensureFreshToken();
    final r = await http
        .get(
            Uri.parse(
                '$_base/api/farmers/warehouse/manage/${Uri.encodeComponent('$relationshipId')}/batches/'),
            headers: _headers(warehouse: true))
        .timeout(const Duration(seconds: 25));
    return _list(_decode(r));
  }

  static Future<Map<String, dynamic>> warehouseJourney(String batchId) async {
    await WarehouseManagerService.ensureFreshToken();
    final r = await http
        .get(
            Uri.parse(
                '$_base/api/farmers/warehouse/manage/batches/${Uri.encodeComponent(batchId)}/journey/'),
            headers: _headers(warehouse: true))
        .timeout(const Duration(seconds: 25));
    return _journeyMap(_decode(r));
  }

  static Future<Map<String, dynamic>> recordArrival(
      {required String batchId,
      required bool arrived,
      DateTime? actualArrival,
      String? quantity,
      String unit = 'kg',
      String notes = ''}) async {
    await WarehouseManagerService.ensureFreshToken();
    final payload = <String, dynamic>{
      'arrived': arrived,
      'unit': unit,
      'notes': notes
    };
    if (arrived && actualArrival != null)
      payload['actual_arrival_at'] = actualArrival.toIso8601String();
    if (quantity != null && quantity.trim().isNotEmpty)
      payload['received_quantity'] = double.tryParse(quantity.trim());
    final r = await http
        .post(
            Uri.parse(
                '$_base/api/farmers/warehouse/manage/batches/${Uri.encodeComponent(batchId)}/arrival/'),
            headers: {
              ..._headers(warehouse: true),
              'Content-Type': 'application/json'
            },
            body: jsonEncode(payload))
        .timeout(const Duration(seconds: 30));
    return _map(_decode(r));
  }

  static Future<Map<String, dynamic>> saveInspection(
      {required String batchId,
      required String quality,
      required String notes,
      required String quantity,
      required String unit,
      required List<({String name, List<int> bytes, String mime})>
          images}) async {
    await WarehouseManagerService.ensureFreshToken();
    final uri = Uri.parse(
        '$_base/api/farmers/warehouse/manage/batches/${Uri.encodeComponent(batchId)}/quality-inspections/');
    final request = http.MultipartRequest('POST', uri);
    final token = _token(warehouse: true);
    request.headers['Accept'] = 'application/json';
    if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io')) {
      request.headers['ngrok-skip-browser-warning'] = 'true';
    }
    if (token != null && token.isNotEmpty)
      request.headers['Authorization'] = 'Bearer $token';
    request.fields['quality_grade'] = quality;
    request.fields['inspection_status'] = 'completed';
    request.fields['notes'] = notes;
    request.fields['unit'] = unit;
    if (quantity.trim().isNotEmpty)
      request.fields['received_quantity'] = quantity.trim();
    for (final image in images) {
      request.files.add(http.MultipartFile.fromBytes('images[]', image.bytes,
          filename: image.name));
    }
    final streamed = await request.send().timeout(const Duration(seconds: 60));
    final response = await http.Response.fromStream(streamed);
    return _map(_decode(response));
  }

  static Future<Map<String, dynamic>> saveDeliveryEstimate(
      {required String batchId,
      required DateTime date,
      String notes = ''}) async {
    await WarehouseManagerService.ensureFreshToken();
    final r = await http
        .patch(
            Uri.parse(
                '$_base/api/farmers/warehouse/manage/batches/${Uri.encodeComponent(batchId)}/delivery-estimate/'),
            headers: {
              ..._headers(warehouse: true),
              'Content-Type': 'application/json'
            },
            body: jsonEncode({
              'expected_onward_delivery_at': date.toIso8601String(),
              'notes': notes
            }))
        .timeout(const Duration(seconds: 30));
    return _map(_decode(r));
  }

  static Future<Map<String, dynamic>> linkRackBookingBatch({
    required int bookingId,
    required String batchId,
    required bool warehouse,
  }) async {
    if (warehouse) await WarehouseManagerService.ensureFreshToken();
    final path = warehouse
        ? '/api/farmers/warehouse/bookings/$bookingId/batch/'
        : '/api/farmers/farmer/rack-bookings/$bookingId/batch/';
    final r = await http
        .patch(
          Uri.parse('$_base$path'),
          headers: _jsonHeaders(warehouse: warehouse),
          body: jsonEncode({'batch_id': batchId}),
        )
        .timeout(const Duration(seconds: 30));
    return _map(_decode(r));
  }

  static Future<Map<String, dynamic>> assignTransport({
    required String batchId,
    required Map<String, dynamic> payload,
  }) async {
    await WarehouseManagerService.ensureFreshToken();
    return _batchAction(batchId, 'transport-assignment', payload,
        token: WarehouseManagerService.token);
  }

  static Future<Map<String, dynamic>> recordPickup({
    required String batchId,
    required Map<String, dynamic> payload,
    String? bearerToken,
  }) {
    final token = bearerToken ?? TransportService.token;
    if (token == null || token.isEmpty) {
      throw StateError('Sign in to the transport account before recording pickup.');
    }
    return _batchAction(
        batchId,
        'pickup',
        payload,
        token: token,
      );
  }

  /// Farmer marks their batch packed and ready while it is still at the farm.
  /// This is intentionally separate from the vehicle's `/pickup/` action.
  static Future<Map<String, dynamic>> markFarmerDispatchReady({
    required String batchId,
    required num quantity,
    String unit = 'kg',
    String notes = '',
  }) async {
    final token = ApiService.accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('Sign in to the farmer account before updating dispatch readiness.');
    }
    final id = Uri.encodeComponent(batchId.trim());
    if (id.isEmpty) throw ArgumentError.value(batchId, 'batchId', 'A batch ID is required.');
    if (!quantity.isFinite || quantity <= 0) {
      throw ArgumentError.value(quantity, 'quantity', 'Enter a quantity greater than zero.');
    }
    final r = await http
        .post(
          Uri.parse('$_base/api/farmers/crop-batches/$id/farmer-dispatch-ready/'),
          headers: _jsonHeaders(warehouse: false),
          body: jsonEncode({
            'quantity': quantity,
            'unit': unit,
            if (notes.trim().isNotEmpty) 'notes': notes.trim(),
          }),
        )
        .timeout(const Duration(seconds: 30));
    final decoded = _decode(r);
    if (decoded is Map) {
      final data = decoded['data'];
      return Map<String, dynamic>.from(data is Map ? data : decoded);
    }
    return {};
  }

  static Future<Map<String, dynamic>> recordOnwardPickup({
    required String batchId,
    required Map<String, dynamic> payload,
    String? bearerToken,
  }) {
    final token = bearerToken ?? TransportService.token;
    if (token == null || token.isEmpty) {
      throw StateError('Sign in to the transport account before recording pickup.');
    }
    return _batchAction(
        batchId,
        'onward-pickup',
        payload,
        token: token,
      );
  }

  static Future<Map<String, dynamic>> recordReceiverReceipt(
      {required String batchId, required Map<String, dynamic> payload}) {
    final token = WholesalerService.token;
    if (token == null || token.isEmpty) {
      throw StateError('Sign in to the wholesaler account before recording receipt.');
    }
    return _batchAction(batchId, 'receiver-receipt', payload, token: token);
  }

  static Future<Map<String, dynamic>> _batchAction(
    String batchId,
    String action,
    Map<String, dynamic> payload, {
    String? token,
  }) async {
    if (token == null || token.isEmpty) {
      throw StateError('An authenticated supply-chain account is required.');
    }
    if (batchId.trim().isEmpty) {
      throw ArgumentError.value(batchId, 'batchId', 'A batch ID is required.');
    }
    final id = Uri.encodeComponent(batchId.trim());
    final r = await http
        .post(
          Uri.parse('$_base/api/farmers/crop-batches/$id/$action/'),
          headers: {
            ..._headers(warehouse: false),
            if (token != null && token.isNotEmpty)
              'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 30));
    return _map(_decode(r));
  }
}
