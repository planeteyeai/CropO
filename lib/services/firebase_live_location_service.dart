// Firebase Realtime Database sync for CropO's live location tracking.
//
// Deliberately matches pc_location_pusher.py's exact structure and
// field names, since that script is the proven-working reference for
// this Firebase project — path, field names, and PUT/replace semantics
// all mirror it so data written from the app and the Python test script
// land in the same shape and are interchangeable in the console.
//
// Path: live_locations/{siteId}/{userId}
//   siteId -> CropO's field.id (the plot being tracked)
//   userId -> the farmer's own ApiService.farmerId
//
// Fields match the script exactly: latitude, longitude, speed, heading,
// accuracy, role, status, updatedAt (epoch milliseconds — matches the
// script's `int(time.time() * 1000)`, not Firebase's ServerValue.timestamp,
// specifically so a value written by the script and one written by the
// app are the same type/shape and comparable).
//
// "role" is fixed to 'FARMER' here — the script's ENGINEER/CRANE/etc.
// values are for the construction-site version of this project; CropO
// only ever writes one kind of entity.

import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import '../config/digitaltwin_firebase_options.dart';

class FirebaseLiveLocationService {
  FirebaseLiveLocationService._();
  static final FirebaseLiveLocationService instance = FirebaseLiveLocationService._();

  FirebaseDatabase? _db;
  bool _initialized = false;

  /// Initializes the secondary Firebase app for this project. Safe to
  /// call multiple times — only actually initializes once.
  Future<void> init() async {
    if (_initialized) return;
    try {
      final app = await Firebase.initializeApp(
        name: DigitalTwinFirebaseOptions.appName,
        options: DigitalTwinFirebaseOptions.android,
      );
      _db = FirebaseDatabase.instanceFor(
        app: app,
        databaseURL: DigitalTwinFirebaseOptions.android.databaseURL,
      );
      _initialized = true;
    } catch (e) {
      // Secondary app may already be initialized (e.g. hot restart in
      // debug mode) — reuse the existing instance rather than failing.
      try {
        final app = Firebase.app(DigitalTwinFirebaseOptions.appName);
        _db = FirebaseDatabase.instanceFor(
          app: app,
          databaseURL: DigitalTwinFirebaseOptions.android.databaseURL,
        );
        _initialized = true;
      } catch (_) {
        // Genuinely unavailable — callers should treat pushes/streams as
        // no-ops rather than crash. Matches the best-effort pattern
        // already used for the main app's FCM initialization.
      }
    }
  }

  /// Pushes this farmer's current location — mirrors push_location() in
  /// pc_location_pusher.py field-for-field. Uses .set(), which is
  /// Realtime Database's equivalent of the script's REST PUT: replaces
  /// this node entirely rather than merging.
  Future<void> pushLocation({
    required String siteId,
    required String userId,
    required double latitude,
    required double longitude,
    double heading = 0.0,
    double speed = 0.0,
    double accuracy = 15.0,
    String role = 'FARMER',
    String status = 'ON_SITE',
  }) async {
    if (!_initialized || _db == null) return;
    try {
      await _db!.ref('live_locations/$siteId/$userId').set({
        'latitude':  latitude,
        'longitude': longitude,
        'speed':     speed,
        'heading':   heading,
        'accuracy':  accuracy,
        'role':      role,
        'status':    status,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {
      // Best-effort — a failed push shouldn't interrupt location
      // tracking; the next successful update will catch it up.
    }
  }

  /// Removes this farmer's node — mirrors remove_location() in the
  /// script, called when tracking stops (e.g. on logout).
  Future<void> removeLocation({required String siteId, required String userId}) async {
    if (!_initialized || _db == null) return;
    try {
      await _db!.ref('live_locations/$siteId/$userId').remove();
    } catch (_) {}
  }

  /// Streams a single farmer's live location.
  Stream<Map<String, dynamic>?> watchLocation({required String siteId, required String userId}) {
    if (!_initialized || _db == null) return const Stream.empty();
    return _db!.ref('live_locations/$siteId/$userId').onValue.map((event) {
      final raw = event.snapshot.value;
      if (raw is Map) return Map<String, dynamic>.from(raw);
      return null;
    });
  }

  /// Streams every entity currently tracked under a site — for a future
  /// "see all farmers/entities on this site" view, if that's ever needed.
  Stream<Map<String, dynamic>> watchSite(String siteId) {
    if (!_initialized || _db == null) return const Stream.empty();
    return _db!.ref('live_locations/$siteId').onValue.map((event) {
      final raw = event.snapshot.value;
      if (raw is Map) return Map<String, dynamic>.from(raw);
      return <String, dynamic>{};
    });
  }
}
