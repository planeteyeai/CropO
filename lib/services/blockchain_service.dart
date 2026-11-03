import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/app_env.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  BLOCKCHAIN SERVICE
//
//  Client for GET /api/farmers/blockchain/verify-batch/<batch_id>/ — a
//  public, no-auth endpoint (any role — farmer, warehouse, transporter,
//  wholesaler, or a QR-scanning consumer — can look up any batch).
//
//  This mirrors the on-chain BatchStatus enum from CropEyeSupplyChain.sol
//  exactly (0-9), so the tracking UI's stepper reflects the real
//  immutable ledger state, not a guess.
// ═══════════════════════════════════════════════════════════════════════════

enum BatchStatus {
  created,               // 0
  assignedToWarehouse,   // 1
  inTransitToWarehouse,  // 2
  receivedAtWarehouse,   // 3
  inStorage,             // 4
  dispatchedToBuyer,     // 5
  inTransitToBuyer,      // 6
  delivered,             // 7
  returnedToWarehouse,   // 8
  cancelled,             // 9
}

extension BatchStatusInfo on BatchStatus {
  static BatchStatus fromCode(int code) {
    if (code < 0 || code >= BatchStatus.values.length) return BatchStatus.created;
    return BatchStatus.values[code];
  }

  int get code => BatchStatus.values.indexOf(this);

  String get label {
    switch (this) {
      case BatchStatus.created: return 'Farm Harvest Registered';
      case BatchStatus.assignedToWarehouse: return 'Assigned to Warehouse';
      case BatchStatus.inTransitToWarehouse: return 'In Transit to Warehouse';
      case BatchStatus.receivedAtWarehouse: return 'Received at Warehouse';
      case BatchStatus.inStorage: return 'In Storage';
      case BatchStatus.dispatchedToBuyer: return 'Dispatched to Buyer';
      case BatchStatus.inTransitToBuyer: return 'In Transit to Buyer';
      case BatchStatus.delivered: return 'Delivered';
      case BatchStatus.returnedToWarehouse: return 'Returned to Warehouse';
      case BatchStatus.cancelled: return 'Cancelled';
    }
  }

  String get emoji {
    switch (this) {
      case BatchStatus.created: return '🌾';
      case BatchStatus.assignedToWarehouse: return '🏭';
      case BatchStatus.inTransitToWarehouse: return '🚚';
      case BatchStatus.receivedAtWarehouse: return '📦';
      case BatchStatus.inStorage: return '🏬';
      case BatchStatus.dispatchedToBuyer: return '📤';
      case BatchStatus.inTransitToBuyer: return '🚛';
      case BatchStatus.delivered: return '✅';
      case BatchStatus.returnedToWarehouse: return '↩️';
      case BatchStatus.cancelled: return '❌';
    }
  }

  /// True for the two off-path exception states — shown as an alert
  /// banner rather than a step in the normal forward stepper.
  bool get isException => this == BatchStatus.returnedToWarehouse || this == BatchStatus.cancelled;
}

/// The normal forward happy-path, in stepper order. Returned/Cancelled are
/// deliberately excluded — they branch off the path rather than extend it.
const List<BatchStatus> kBatchHappyPath = [
  BatchStatus.created,
  BatchStatus.assignedToWarehouse,
  BatchStatus.inTransitToWarehouse,
  BatchStatus.receivedAtWarehouse,
  BatchStatus.inStorage,
  BatchStatus.dispatchedToBuyer,
  BatchStatus.inTransitToBuyer,
  BatchStatus.delivered,
];

class BlockchainHashCheck {
  final bool match;
  final String databaseHash;
  final String blockchainHash;
  const BlockchainHashCheck({required this.match, required this.databaseHash, required this.blockchainHash});

  factory BlockchainHashCheck.fromJson(Map<String, dynamic> j) => BlockchainHashCheck(
    match: j['match'] == true,
    databaseHash: j['database_hash']?.toString() ?? '',
    blockchainHash: j['blockchain_hash']?.toString() ?? '',
  );
}

class TransactionLogEntry {
  final int id;
  final String txType;
  final String txTypeLabel;
  final String status; // 'synced' | 'pending' | 'failed'
  final String? txHash;
  final String? explorerUrl;
  final String sourceModel;
  final int? sourceId;
  final int retryCount;
  final String? lastError;
  final DateTime? createdAt;
  final DateTime? syncedAt;

  const TransactionLogEntry({
    required this.id,
    required this.txType,
    required this.txTypeLabel,
    required this.status,
    this.txHash,
    this.explorerUrl,
    required this.sourceModel,
    this.sourceId,
    required this.retryCount,
    this.lastError,
    this.createdAt,
    this.syncedAt,
  });

  factory TransactionLogEntry.fromJson(Map<String, dynamic> j) => TransactionLogEntry(
    id: (j['id'] as num?)?.toInt() ?? 0,
    txType: j['tx_type']?.toString() ?? '',
    txTypeLabel: j['tx_type_label']?.toString() ?? j['tx_type']?.toString() ?? '',
    status: j['status']?.toString() ?? 'pending',
    txHash: j['tx_hash']?.toString(),
    explorerUrl: j['explorer_url']?.toString(),
    sourceModel: j['source_model']?.toString() ?? '',
    sourceId: (j['source_id'] as num?)?.toInt(),
    retryCount: (j['retry_count'] as num?)?.toInt() ?? 0,
    lastError: j['last_error']?.toString(),
    createdAt: DateTime.tryParse(j['created_at']?.toString() ?? ''),
    syncedAt: DateTime.tryParse(j['synced_at']?.toString() ?? ''),
  );
}

class OnChainRecordGroup {
  final int count;
  final List<Map<String, dynamic>> records;
  const OnChainRecordGroup({required this.count, required this.records});

  factory OnChainRecordGroup.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const OnChainRecordGroup(count: 0, records: []);
    return OnChainRecordGroup(
      count: (j['count'] as num?)?.toInt() ?? 0,
      records: (j['records'] as List?)?.cast<Map<String, dynamic>>() ?? [],
    );
  }
}

class BatchVerification {
  final String batchId;
  final bool verified;
  final String message;

  final BlockchainHashCheck? farmerIdentity;
  final BlockchainHashCheck? cropDetails;
  final BlockchainHashCheck? batchDataCheck;

  final BatchStatus status;
  final String currentOwnerWallet;
  final String farmerWallet;
  final String assignedWarehouseWallet;
  final DateTime? createdAt;

  final OnChainRecordGroup usageRecords;
  final OnChainRecordGroup warehouseRecords;
  final OnChainRecordGroup transportRecords;
  final OnChainRecordGroup rackBookingRecords;

  final List<TransactionLogEntry> transactionLog;

  /// New, additive — the richer shipment-specific view (dated timeline,
  /// per-event sync status, journey direction). Null for a response from
  /// before this field existed, or if the backend didn't include it.
  final ShipmentTrackingInfo? shipmentTracking;

  final String? farmerName;
  final String? village;
  final String? district;
  final String? state;
  final String? plotName;
  final double? latitude;
  final double? longitude;

  final String? cropName;
  final String? cropVariety;
  final String? irrigationType;
  final String? plantationDate;
  final double? quantityTons;
  final double? pricePerKg;

  const BatchVerification({
    required this.batchId,
    required this.verified,
    required this.message,
    this.farmerIdentity,
    this.cropDetails,
    this.batchDataCheck,
    required this.status,
    required this.currentOwnerWallet,
    required this.farmerWallet,
    required this.assignedWarehouseWallet,
    this.createdAt,
    required this.usageRecords,
    required this.warehouseRecords,
    required this.transportRecords,
    required this.rackBookingRecords,
    required this.transactionLog,
    this.shipmentTracking,
    this.farmerName,
    this.village,
    this.district,
    this.state,
    this.plotName,
    this.latitude,
    this.longitude,
    this.cropName,
    this.cropVariety,
    this.irrigationType,
    this.plantationDate,
    this.quantityTons,
    this.pricePerKg,
  });

  factory BatchVerification.fromJson(Map<String, dynamic> j) {
    final verification = j['verification_details'] as Map<String, dynamic>? ?? {};
    final blockchain = j['blockchain'] as Map<String, dynamic>? ?? {};
    final onChain = j['on_chain_records'] as Map<String, dynamic>? ?? {};
    final txLog = j['transaction_log'] as Map<String, dynamic>? ?? {};
    final dbValues = j['database_values'] as Map<String, dynamic>? ?? {};
    final farmer = dbValues['farmer'] as Map<String, dynamic>? ?? {};
    final location = farmer['location'] as Map<String, dynamic>? ?? {};
    final plotLocation = dbValues['plot_location'] as Map<String, dynamic>? ?? {};
    final cropDetails = dbValues['crop_details'] as Map<String, dynamic>? ?? {};
    final batchData = dbValues['batch_data'] as Map<String, dynamic>? ?? {};

    return BatchVerification(
      batchId: j['batch_id']?.toString() ?? '',
      verified: j['verified'] == true,
      message: j['message']?.toString() ?? '',
      farmerIdentity: verification['farmer_identity'] != null
          ? BlockchainHashCheck.fromJson(verification['farmer_identity']) : null,
      cropDetails: verification['crop_details'] != null
          ? BlockchainHashCheck.fromJson(verification['crop_details']) : null,
      batchDataCheck: verification['batch_data'] != null
          ? BlockchainHashCheck.fromJson(verification['batch_data']) : null,
      status: BatchStatusInfo.fromCode((blockchain['status_code'] as num?)?.toInt() ?? 0),
      currentOwnerWallet: blockchain['current_owner']?.toString() ?? '',
      farmerWallet: blockchain['farmer_wallet']?.toString() ?? '',
      assignedWarehouseWallet: blockchain['assigned_warehouse_wallet']?.toString() ?? '',
      createdAt: DateTime.tryParse(blockchain['created_at']?.toString() ?? ''),
      usageRecords: OnChainRecordGroup.fromJson(onChain['usage_records']),
      warehouseRecords: OnChainRecordGroup.fromJson(onChain['warehouse_records']),
      transportRecords: OnChainRecordGroup.fromJson(onChain['transport_records']),
      rackBookingRecords: OnChainRecordGroup.fromJson(onChain['rack_booking_records']),
      transactionLog: ((txLog['entries'] as List?) ?? [])
          .map((e) => TransactionLogEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
      shipmentTracking: j['shipment_tracking'] is Map
          ? ShipmentTrackingInfo.fromJson(Map<String, dynamic>.from(j['shipment_tracking'] as Map))
          : null,
      farmerName: farmer['name']?.toString(),
      village: location['village']?.toString(),
      district: location['district']?.toString(),
      state: location['state']?.toString(),
      plotName: plotLocation['plot_name']?.toString(),
      latitude: (plotLocation['latitude'] as num?)?.toDouble(),
      longitude: (plotLocation['longitude'] as num?)?.toDouble(),
      cropName: cropDetails['crop_name']?.toString(),
      cropVariety: cropDetails['variety']?.toString(),
      irrigationType: cropDetails['irrigation_type']?.toString(),
      plantationDate: cropDetails['plantation_date']?.toString(),
      quantityTons: (batchData['quantity_tons'] as num?)?.toDouble(),
      pricePerKg: (batchData['price_per_kg'] as num?)?.toDouble(),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  SHIPMENT TRACKING  —  the `shipment_tracking` block added to both
//  verify-batch (public) and tracking (farmer JWT) responses by the new
//  Shipment Workflow. Parsed additively onto BatchVerification below —
//  every existing field on BatchVerification is untouched, this is purely
//  new data riding alongside it in the same response.
// ═══════════════════════════════════════════════════════════════════════════

DateTime? _unixSecondsToDateTime(dynamic v) {
  if (v == null) return null;
  final seconds = v is num ? v.toInt() : int.tryParse(v.toString());
  if (seconds == null) return null;
  return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
}

/// One checkpoint in `shipment_tracking.timeline` — a real, dated step the
/// courier-style stepper can show instead of just "reached / not reached".
class ShipmentTimelineEntry {
  final int index;
  final int statusCode;
  final String status;
  final DateTime? occurredAt; // the real-world moment this happened
  final DateTime? recordedAt; // when it was saved to the backend
  final bool payloadVerified;

  const ShipmentTimelineEntry({
    required this.index,
    required this.statusCode,
    required this.status,
    this.occurredAt,
    this.recordedAt,
    required this.payloadVerified,
  });

  factory ShipmentTimelineEntry.fromJson(Map<String, dynamic> j) => ShipmentTimelineEntry(
        index: (j['index'] as num?)?.toInt() ?? 0,
        statusCode: (j['status_code'] as num?)?.toInt() ?? 0,
        status: j['status']?.toString() ?? '',
        occurredAt: _unixSecondsToDateTime(j['occurred_at']),
        recordedAt: _unixSecondsToDateTime(j['recorded_at']),
        payloadVerified: j['payload_verified'] == true,
      );
}

/// One entry in `shipment_tracking.events` — the physical event itself
/// (pickup / warehouse arrival / retail release), with its own sync state
/// and raw details (vehicle number, wallet, temperature, etc. — these vary
/// per event_type, so kept as a raw map rather than one rigid shape).
class ShipmentEventEntry {
  final String eventType;
  final String status; // blockchain sync status for this event: pending/synced/failed
  final int resultingStatusCode;
  final String journeyDirection; // e.g. "to_warehouse" | "to_buyer"
  final String? txHash;
  final Map<String, dynamic> eventData;

  const ShipmentEventEntry({
    required this.eventType,
    required this.status,
    required this.resultingStatusCode,
    required this.journeyDirection,
    this.txHash,
    required this.eventData,
  });

  /// Best-effort Polygonscan link built client-side, since events[] (unlike
  /// the older transaction_log) only gives a bare tx_hash, no ready-made
  /// explorer_url. Assumes Polygon mainnet — flip to amoy.polygonscan.com
  /// if this deployment is actually still on testnet.
  String? get explorerUrl =>
      (txHash != null && txHash!.isNotEmpty) ? 'https://polygonscan.com/tx/$txHash' : null;

  factory ShipmentEventEntry.fromJson(Map<String, dynamic> j) => ShipmentEventEntry(
        eventType: j['event_type']?.toString() ?? '',
        status: j['status']?.toString() ?? '',
        resultingStatusCode: (j['resulting_status_code'] as num?)?.toInt() ?? 0,
        journeyDirection: j['journey_direction']?.toString() ?? '',
        txHash: j['tx_hash']?.toString(),
        eventData: (j['event_data'] as Map?)?.cast<String, dynamic>() ?? {},
      );
}

/// `shipment_tracking.verification_status` — six possible values per spec.
enum ShipmentVerificationStatus {
  verified, pending, failed, mismatch, noPhysicalEvents, unavailable, missingOnChain, unknown;

  static ShipmentVerificationStatus fromString(String s) {
    switch (s) {
      case 'verified': return ShipmentVerificationStatus.verified;
      case 'pending': return ShipmentVerificationStatus.pending;
      case 'failed': return ShipmentVerificationStatus.failed;
      case 'mismatch': return ShipmentVerificationStatus.mismatch;
      case 'no_physical_events': return ShipmentVerificationStatus.noPhysicalEvents;
      case 'unavailable': return ShipmentVerificationStatus.unavailable;
      case 'missing_on_chain': return ShipmentVerificationStatus.missingOnChain;
      default: return ShipmentVerificationStatus.unknown;
    }
  }

  String get label {
    switch (this) {
      case ShipmentVerificationStatus.verified: return 'Verified';
      case ShipmentVerificationStatus.pending: return 'Verification pending';
      case ShipmentVerificationStatus.failed: return 'Verification failed';
      case ShipmentVerificationStatus.mismatch: return 'Data mismatch';
      case ShipmentVerificationStatus.noPhysicalEvents: return 'No shipment events yet';
      case ShipmentVerificationStatus.unavailable: return 'Tracking unavailable';
      case ShipmentVerificationStatus.missingOnChain: return 'Missing on-chain record';
      case ShipmentVerificationStatus.unknown: return 'Unknown';
    }
  }
}

class ShipmentTrackingInfo {
  final bool available;
  final int capabilityVersion;
  final ShipmentVerificationStatus verificationStatus;
  final bool? verified; // true | false | null
  final int currentStatusCode;
  final String currentStatus;
  final List<ShipmentTimelineEntry> timeline;
  final List<ShipmentEventEntry> events;
  final List<String> readErrors;

  const ShipmentTrackingInfo({
    required this.available,
    required this.capabilityVersion,
    required this.verificationStatus,
    this.verified,
    required this.currentStatusCode,
    required this.currentStatus,
    required this.timeline,
    required this.events,
    required this.readErrors,
  });

  factory ShipmentTrackingInfo.fromJson(Map<String, dynamic> j) => ShipmentTrackingInfo(
        available: j['available'] == true,
        capabilityVersion: (j['capability_version'] as num?)?.toInt() ?? 0,
        verificationStatus:
            ShipmentVerificationStatus.fromString(j['verification_status']?.toString() ?? ''),
        verified: j['verified'] is bool ? j['verified'] as bool : null,
        currentStatusCode: (j['current_status_code'] as num?)?.toInt() ?? 0,
        currentStatus: j['current_status']?.toString() ?? '',
        timeline: ((j['timeline'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => ShipmentTimelineEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        events: ((j['events'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => ShipmentEventEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        readErrors: ((j['read_errors'] as List?) ?? []).map((e) => e.toString()).toList(),
      );
}

class BlockchainApiException implements Exception {
  final String message;
  final int? statusCode;
  const BlockchainApiException(this.message, {this.statusCode});
  @override
  String toString() => message;
}

class BlockchainService {
  BlockchainService._();

  /// Accepts either 'CROP-133' or plain '133', matching the backend's own
  /// flexible parsing — no need to format it client-side.
  static Future<BatchVerification> verifyBatch(String batchId) async {
    final trimmed = batchId.trim();
    if (trimmed.isEmpty) {
      throw const BlockchainApiException('Enter a batch ID to track.');
    }
    final url = '${AppEnv.apiBaseUrl}/api/farmers/blockchain/verify-batch/$trimmed/';
    try {
      final resp = await http.get(Uri.parse(url), headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        return BatchVerification.fromJson(body);
      }
      if (resp.statusCode == 404) {
        throw BlockchainApiException("Batch '$trimmed' not found.", statusCode: 404);
      }
      throw BlockchainApiException('Could not load this batch (HTTP ${resp.statusCode}).',
          statusCode: resp.statusCode);
    } on BlockchainApiException {
      rethrow;
    } catch (_) {
      throw const BlockchainApiException('Could not reach the tracking server. Check your connection.');
    }
  }
}
