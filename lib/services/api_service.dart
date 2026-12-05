import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:typed_data';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_env.dart';
import 'api_response_cache.dart';

/// Turns whatever a Django REST response put under "message" / "detail" /
/// "error" into one readable line. DRF reports validation failures as nested
/// maps and lists, e.g.
///   {"distance_slabs": {"0": {"to_km": ["A valid integer is required."]}}}
/// and calling .toString() on that shows the user raw braces and field names.
String flattenServerMessage(dynamic m) {
  if (m == null) return '';
  if (m is String) return m.trim();
  if (m is List) {
    return m.map(flattenServerMessage).where((s) => s.isNotEmpty).join(' ');
  }
  if (m is Map) {
    final parts = <String>[];
    m.forEach((k, v) {
      final inner = flattenServerMessage(v);
      if (inner.isEmpty) return;
      final key = k.toString();
      final label = key.replaceAll('_', ' ');
      // Show a field name only when it adds information: skip list indexes,
      // generic keys, and a label the nested message already starts with.
      final skipLabel = int.tryParse(key) != null ||
          key == 'message' || key == 'detail' || key == 'non_field_errors' ||
          inner.startsWith('$label:');
      parts.add(skipLabel ? inner : '$label: $inner');
    });
    return parts.join(' ');
  }
  return m.toString();
}

/// An error whose text came straight from the server's own response body and
/// is already written for the user (quota reached, validation failed, ...).
/// ApiService.friendlyError shows these as-is instead of pattern-matching
/// digits inside them (a message mentioning "500 km" must not be mistaken
/// for an HTTP 500).
class ServerMessageException implements Exception {
  final String message;
  final int? statusCode;
  ServerMessageException(this.message, [this.statusCode]);
  @override
  String toString() => message;
}

/// The backend's own pagination helper wraps lists as
/// {success, count, next, previous, data: [...]}, but the API doc for these
/// endpoints shows {count, next, previous, results: [...]} (the stock DRF
/// shape), and the deployed server can be newer than either. A loader that
/// hardcodes ONE key silently shows an empty list when the server uses the
/// other, so a quotation, booking or farmer exists but the screen shows
/// nothing. This puts the list under 'data' whichever of the known shapes
/// the server used, so existing `j['data'] is List` code keeps working.
dynamic normalizeEnvelope(dynamic j) {
  if (j is! Map) return j;
  final Map src = j;
  if (src['data'] is List) return j;
  // Explicitly typed on purpose: a literal built from a Map<dynamic,dynamic>
  // spread would NOT be a Map<String,dynamic> at runtime, and callers cast
  // the result to exactly that.
  Map<String, dynamic> withData(Object? list) =>
      Map<String, dynamic>.from(src)..['data'] = list;
  const keys = ['results', 'bookings', 'items'];
  for (final k in keys) {
    if (src[k] is List) return withData(src[k]);
  }
  final d = src['data']; // a paginated list nested one level down
  if (d is Map) {
    for (final k in keys) {
      if (d[k] is List) return withData(d[k]);
    }
  }
  return j;
}

class ApiService {
  static String get baseUrl => AppEnv.apiBaseUrl;
  static Future<List<Map<String, dynamic>>>? _availableVehiclesInFlight;

  static Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Accept':       'application/json',
    ...AppEnv.farmerApiAuthHeaders(),
    if (baseUrl.contains('ngrok-free.dev') || baseUrl.contains('ngrok.io'))
      'ngrok-skip-browser-warning': 'true',
  };

  static String? accessToken;
  static String? refreshToken;
  static int?    farmerId;
  static Map<String, dynamic> lastAuthResponse = {};
  static String? farmVillage;
  static String? farmDistrict;
  static String? farmState;

  // ─────────────────────────────────────────────────────────────────
  // PERSISTENCE
  // ─────────────────────────────────────────────────────────────────
  static Future<void> saveFarmerId(int id) async {
    farmerId = id;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('farmer_id', id);
    dev.log('saveFarmerId → $id');
  }

  static Future<void> saveFarmLocation({
    String village = '',
    required String district,
    required String state,
  }) async {
    farmVillage  = village.trim();
    farmDistrict = district.trim();
    farmState    = state.trim();
    final prefs  = await SharedPreferences.getInstance();
    await prefs.setString('farm_village',  village.trim());
    await prefs.setString('farm_district', district.trim());
    await prefs.setString('farm_state',    state.trim());
  }

  static Future<void> restoreFarmerId() async {
    if (farmerId != null) return;
    final prefs  = await SharedPreferences.getInstance();
    final stored = prefs.getInt('farmer_id');
    if (stored != null && stored > 0) {
      farmerId = stored;
      dev.log('restoreFarmerId → $stored');
    }
    farmVillage  = prefs.getString('farm_village');
    farmDistrict = prefs.getString('farm_district');
    farmState    = prefs.getString('farm_state');
  }

  static Future<void> clearFarmerId() async {
    farmerId     = null;
    farmVillage  = null;
    farmDistrict = null;
    farmState    = null;
    final prefs  = await SharedPreferences.getInstance();
    await prefs.remove('farmer_id');
    await prefs.remove('farm_village');
    await prefs.remove('farm_district');
    await prefs.remove('farm_state');
  }

  static Future<void> saveTokens() async {
    if (accessToken == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('access_token',  accessToken!);
    if (refreshToken != null) {
      await prefs.setString('refresh_token', refreshToken!);
    }
  }

  static Future<bool> restoreSession() async {
    final prefs   = await SharedPreferences.getInstance();
    final access  = prefs.getString('access_token');
    final refresh = prefs.getString('refresh_token');
    if (access == null || access.isEmpty) return false;
    accessToken  = access;
    refreshToken = refresh;
    await restoreFarmerId();
    dev.log('restoreSession: farmerId=$farmerId');
    return true;
  }

  static Future<void> clearTokens() async {
    accessToken  = null;
    refreshToken = null;
    final prefs  = await SharedPreferences.getInstance();
    await prefs.remove('access_token');
    await prefs.remove('refresh_token');
  }

  // ─────────────────────────────────────────────────────────────────
  // PLOT CACHE
  // ─────────────────────────────────────────────────────────────────
  static const _kPlotsCache = 'plots_cache_json';

  static Future<void> savePlotsCache(List<Map<String, dynamic>> plots) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPlotsCache, jsonEncode(plots));
    } catch (e) { dev.log('savePlotsCache error: $e'); }
  }

  static Future<List<Map<String, dynamic>>> loadPlotsCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw   = prefs.getString(_kPlotsCache);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) { dev.log('loadPlotsCache error: $e'); }
    return [];
  }

  static Future<void> clearPlotsCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kPlotsCache);
    } catch (e) { dev.log('clearPlotsCache error: $e'); }
  }

  // ─────────────────────────────────────────────────────────────────
  // SELECTED PLOT — last active plot per farmer (dashboard + APIs)
  // ─────────────────────────────────────────────────────────────────
  static String _selectedFieldKey() =>
      'selected_field_id_${farmerId ?? 0}';

  static Future<void> saveSelectedFieldId(String plotId) async {
    if (plotId.isEmpty) return;
    try {
      await restoreFarmerId();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_selectedFieldKey(), plotId);
      dev.log('saveSelectedFieldId → $plotId');
    } catch (e) {
      dev.log('saveSelectedFieldId error: $e');
    }
  }

  static Future<String?> loadSelectedFieldId() async {
    try {
      await restoreFarmerId();
      if (farmerId == null || farmerId! <= 0) return null;
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getString(_selectedFieldKey());
      return (id != null && id.isNotEmpty) ? id : null;
    } catch (e) {
      dev.log('loadSelectedFieldId error: $e');
      return null;
    }
  }

  static Future<void> clearSelectedFieldId() async {
    try {
      await restoreFarmerId();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_selectedFieldKey());
    } catch (e) {
      dev.log('clearSelectedFieldId error: $e');
    }
  }

  // ─────────────────────────────────────────────────────────────────
  // ALERT CACHE  — persisted so alerts load instantly on next login
  // ─────────────────────────────────────────────────────────────────
  static const _kAlertsCache = 'alerts_cache_json';

  static Future<void> saveAlertsCache(List<Map<String, dynamic>> alerts) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kAlertsCache, jsonEncode(alerts));
    } catch (e) { dev.log('saveAlertsCache error: $e'); }
  }

  static Future<List<Map<String, dynamic>>> loadAlertsCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kAlertsCache);
      if (raw == null) return [];
      final list = jsonDecode(raw);
      return (list as List).cast<Map<String, dynamic>>();
    } catch (e) { dev.log('loadAlertsCache error: $e'); return []; }
  }

  static Future<void> clearAlertsCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kAlertsCache);
    } catch (e) { dev.log('clearAlertsCache error: $e'); }
  }

  // ── Dismissed-alert tracking ─────────────────────────────────────────
  // Once a farmer has seen an alert (tapped it, or skipped past the alert
  // feed it was shown in), it shouldn't keep reappearing every time the
  // app opens — the alert feed used to show the exact same cached alerts
  // on every single launch with no memory of what had already been seen.
  // Stored as a capped set of alert IDs, not a boolean per alert, since
  // alert IDs are already the natural dedup key used elsewhere
  // (AlertFeedGenerator only adds an alert if its id isn't already present).
  static const _kDismissedAlertIds = 'dismissed_alert_ids_v1';
  static const _maxDismissedIdsStored = 500; // keep this from growing forever

  static Future<Set<String>> loadDismissedAlertIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_kDismissedAlertIds);
      return raw?.toSet() ?? <String>{};
    } catch (e) {
      dev.log('loadDismissedAlertIds error: $e');
      return <String>{};
    }
  }

  static Future<void> markAlertsDismissed(Iterable<String> alertIds) async {
    if (alertIds.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getStringList(_kDismissedAlertIds)?.toSet() ?? <String>{};
      existing.addAll(alertIds);
      // Keep only the most recent N — a plain Set has no order, but this
      // is a soft cap against unbounded growth over months of use, not a
      // precise LRU; occasionally over-trimming a very old dismissed id
      // just means that one specific old alert could resurface once,
      // which is harmless.
      final capped = existing.length > _maxDismissedIdsStored
          ? existing.skip(existing.length - _maxDismissedIdsStored).toSet()
          : existing;
      await prefs.setStringList(_kDismissedAlertIds, capped.toList());
    } catch (e) { dev.log('markAlertsDismissed error: $e'); }
  }



  // ── Network connectivity check ─────────────────────────────────────────
  static Future<bool> hasNetwork() async {
    try {
      final result = await Connectivity().checkConnectivity();
      return result.any((r) => r != ConnectivityResult.none);
    } catch (_) { return true; }
  }

  // ── User-friendly error messages ───────────────────────────────────────
  static String friendlyError(Object e) {
    if (e is ServerMessageException && e.message.isNotEmpty) return e.message;
    final msg = e.toString();
    if (msg.contains('SocketException') || msg.contains('Failed host lookup') ||
        msg.contains('No address associated') || msg.contains('errno = 7') ||
        msg.contains('Network is unreachable') || msg.contains('Connection refused') ||
        msg.contains('ClientException') || msg.contains('Failed to fetch') ||
        msg.contains('XMLHttpRequest')) {
      // On Flutter web this often means CORS / blocked header, not offline.
      return 'Unable to connect. Please check your internet connection.';
    }
    if (msg.contains('TimeoutException') || msg.contains('timed out')) {
      if (msg.toLowerCase().contains('log in')) {
        return 'Registration is taking too long. If your account was created, please log in.';
      }
      return 'Request timed out. Please try again.';
    }
    if (msg.contains('401') || msg.contains('Unauthorized')) {
      return 'Session expired. Please login again.';
    }
    if (msg.contains('403') || msg.contains('Forbidden')) {
      return 'Access denied. Please login again.';
    }
    if (msg.contains('500') || msg.contains('Internal Server')) {
      return 'Something went wrong on our server. Please try again later.';
    }
    if (msg.contains('502') || msg.contains('503') || msg.contains('504')) {
      return 'Service temporarily unavailable. Please try again in a moment.';
    }
    if (msg.contains('404')) {
      return 'Could not reach the server. Please check your connection and try again.';
    }
    if (msg.contains('<!doctype') || msg.contains('FormatException') ||
        msg.contains('is not valid JSON') || msg.contains('Unexpected character')) {
      return 'Received an unexpected response. Please try again.';
    }
    // Show the exception message but strip class prefixes — never show raw
    // URLs, hostnames, HTTP codes, or "API" jargon to farmers.
    var clean = msg
        .replaceFirst('Exception: ', '')
        .replaceFirst('ClientException: ', '')
        .replaceAll(RegExp(r'HTTPS?\s*\d{3}', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bAPI\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    if (clean.contains('://') || clean.contains('uri=') ||
        clean.contains('.app') || clean.contains('.railway') ||
        clean.contains('.env') || clean.contains('GEMINI') ||
        RegExp(r'\d{3}').hasMatch(clean) && clean.toLowerCase().contains('http')) {
      return 'Something went wrong. Please try again.';
    }
    return clean.isNotEmpty ? clean : 'Something went wrong. Please try again.';
  }

  static Map<String, String> get _authHeaders => {
    ..._headers,
    ...AppEnv.farmerApiAuthHeaders(farmerJwt: accessToken),
  };

  static Future<http.Response> _post(String url, Map body,
      {bool auth = false}) async {
    final hdrs = auth ? _authHeaders : _headers;
    dev.log('► POST $url');
    var r = await http.post(Uri.parse(url),
        headers: hdrs, body: jsonEncode(body));
    dev.log('◄ ${r.statusCode} $url');
    if (r.statusCode == 401 && auth &&
        !url.contains('token/refresh') && !url.contains('login')) {
      try {
        await refreshAccessToken();
        r = await http.post(Uri.parse(url),
            headers: _authHeaders, body: jsonEncode(body));
        dev.log('◄ ${r.statusCode} $url (after refresh)');
      } catch (e) { dev.log('auto-refresh failed: $e'); }
    }
    return r;
  }

  static Future<http.Response> _get(String url) async {
    dev.log('► GET $url');
    var r = await http.get(Uri.parse(url), headers: _authHeaders);
    dev.log('◄ ${r.statusCode} $url');
    if (r.statusCode == 401 && !url.contains('token/refresh')) {
      try {
        await refreshAccessToken();
        r = await http.get(Uri.parse(url), headers: _authHeaders);
        dev.log('◄ ${r.statusCode} $url (after refresh)');
      } catch (e) { dev.log('auto-refresh failed: $e'); }
    }
    return r;
  }

  static Future<http.Response> _patch(String url, Map body) async {
    dev.log('► PATCH $url');
    var r = await http.patch(Uri.parse(url),
        headers: _authHeaders, body: jsonEncode(body));
    dev.log('◄ ${r.statusCode} $url');
    if (r.statusCode == 401 && !url.contains('token/refresh')) {
      try {
        await refreshAccessToken();
        r = await http.patch(Uri.parse(url),
            headers: _authHeaders, body: jsonEncode(body));
        dev.log('◄ ${r.statusCode} $url (after refresh)');
      } catch (e) { dev.log('auto-refresh failed: $e'); }
    }
    return r;
  }

  // ─────────────────────────────────────────────────────────────────
  // LOGIN  POST /api/farmers/login/
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> login({
    required String phoneNumber,
    required String password,
  }) async {
    final r = await _post(
      '$baseUrl/api/farmers/login/',
      {'phone_number': phoneNumber, 'password': password},
    );
    if (r.statusCode == 200 || r.statusCode == 201) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      accessToken      = data['access']  as String?;
      refreshToken     = data['refresh'] as String?;
      lastAuthResponse = data;
      _extractFarmerId(data);
      await saveTokens();
      dev.log('LOGIN → farmerId=$farmerId');
      return data;
    }
    final err = _safeJson(r.body);
    throw Exception(err['error'] ?? err['detail'] ?? 'Login failed (${r.statusCode})');
  }

  // ─────────────────────────────────────────────────────────────────
  // LOGOUT  POST /api/farmers/logout/
  // ─────────────────────────────────────────────────────────────────
  static Future<void> logout() async {
    try {
      if (refreshToken != null) {
        await _post(
          '$baseUrl/api/farmers/logout/',
          {'refresh': refreshToken},
          auth: true,
        );
      }
    } catch (_) {}
    accessToken      = null;
    refreshToken     = null;
    lastAuthResponse = {};
    await clearFarmerId();
    await clearTokens();
    await clearPlotsCache();
  }

  // ─────────────────────────────────────────────────────────────────
  // DELETE ACCOUNT  DELETE /api/farmers/delete-account/
  // ─────────────────────────────────────────────────────────────────
  static Future<void> deleteAccount({required String password}) async {
    final r = await _delete(
      '$baseUrl/api/farmers/delete-account/',
      body: {'password': password, 'confirm': true},
      auth: true,
    );
    if (r.statusCode != 200 && r.statusCode != 204) {
      final d = _safeJson(r.body);
      throw Exception(d['detail'] ?? d['error'] ?? 'Delete failed (${r.statusCode})');
    }
    // Clear all local state
    accessToken      = null;
    refreshToken     = null;
    lastAuthResponse = {};
    await clearFarmerId();
    await clearTokens();
    await clearPlotsCache();
    await clearAlertsCache();
  }

  // Helper: authenticated DELETE with JSON body
  static Future<http.Response> _delete(String url,
      {Map<String, dynamic>? body, bool auth = false}) async {
    final headers = {
      'Content-Type': 'application/json',
      if (auth && accessToken != null) 'Authorization': 'Bearer $accessToken',
    };
    return http.delete(
      Uri.parse(url),
      headers: headers,
      body: body != null ? jsonEncode(body) : null,
    );
  }


  // ─────────────────────────────────────────────────────────────────
  // TOKEN REFRESH  POST /api/farmers/token/refresh/
  // ─────────────────────────────────────────────────────────────────
  static Future<String> refreshAccessToken() async {
    if (refreshToken == null) throw Exception('No refresh token');
    final r = await http.post(
      Uri.parse('$baseUrl/api/farmers/token/refresh/'),
      headers: _headers,
      body: jsonEncode({'refresh': refreshToken}),
    );
    dev.log('◄ ${r.statusCode} token/refresh');
    if (r.statusCode == 200) {
      accessToken = (jsonDecode(r.body) as Map)['access'] as String;
      await saveTokens();
      return accessToken!;
    }
    throw Exception('Token refresh failed: ${r.statusCode}');
  }

  // ─────────────────────────────────────────────────────────────────
  // REGISTER  POST /api/farmers/register/
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> registerFarmer({
    required String firstName,   required String lastName,
    required String username,    required String email,
    required String password,    required String phoneNumber,
    required String village,     required String taluka,
    required String district,    required String state,
    required String cropType,    required String cropVariety,
    required String plantationDate, required String irrigationType,
    String soilType = 'Clay Loam',
    int sandPct = 29, int siltPct = 34, int clayPct = 37,
    // s3_key from PhotoUploadService.upload(purpose: 'farmer_profile'),
    // e.g. "Farmer/15/a1b2c3.jpg" — per the Farmer Profile Photo API doc.
    String profilePicture = '',
    /// Preferred language as the backend expects it, e.g. `"Marathi"`,
    /// `"English"`, `"Hindi"` (not locale codes like `mr`).
    String language = 'English',
    /// Planting spacing in metres → `registration.crop_details.spacing_a/b`.
    /// Only sent when [cropType] is non-empty. Omit / null when blank.
    double? spacingA,
    double? spacingB,
  }) async {
    // ngrok often commits the farmer before the HTTP response returns.
    // Long timeout + login recovery if the client times out first.
    final hasCrop = cropType.trim().isNotEmpty;
    double? spacingForApi(double? m) {
      if (!hasCrop || m == null || m <= 0) return null;
      final r = double.parse(m.toStringAsFixed(2));
      if (r < 0 || r > 999.99) return null;
      return r;
    }
    final a = spacingForApi(spacingA);
    final b = spacingForApi(spacingB);

    final cropDetails = <String, dynamic>{
      'crop_type':       cropType,
      'crop_variety':    cropVariety,
      'plantation_date': plantationDate,
      'irrigation_type': irrigationType,
      if (a != null) 'spacing_a': a,
      if (b != null) 'spacing_b': b,
    };

    final body = {
      'registration': {
        'personal_info': {
          'username':      username,
          'password':      password,
          'first_name':    firstName,
          'last_name':     lastName,
          'email_address': email,
          'phone_number':  phoneNumber,
          'village':       village,
          'taluka':        taluka,
          'district':      district,
          'state':         state,
          'language':      language,
          if (profilePicture.isNotEmpty) 'profile_picture': profilePicture,
        },
        'location_info': {
          'village':  village,
          'taluka':   taluka,
          'district': district,
          'state':    state,
        },
        'crop_details': cropDetails,
        'soil_details': {
          'soil_type': soilType,
          'sand':      sandPct,
          'silt':      siltPct,
          'clay':      clayPct,
        },
      }
    };

    // Debug: confirm spacing_a / spacing_b keys reach the wire.
    assert(() {
      // ignore: avoid_print
      print('REGISTER body=${jsonEncode(body)}');
      return true;
    }());
    dev.log('REGISTER body=${jsonEncode(body)}');

    http.Response r;
    try {
      r = await _post('$baseUrl/api/farmers/register/', body)
          .timeout(const Duration(seconds: 180));
    } on TimeoutException {
      dev.log('REGISTER timed out — trying login recovery');
      final recovered = await _recoverRegistrationViaLogin(
        phoneNumber: phoneNumber,
        password: password,
      );
      if (recovered != null) return recovered;
      throw TimeoutException(
        'Registration timed out. If your account was created, please log in.',
      );
    }

    if (r.statusCode == 200 || r.statusCode == 201) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      lastAuthResponse = data;
      if (data['access']  != null) accessToken  = data['access']  as String?;
      if (data['refresh'] != null) refreshToken = data['refresh'] as String?;
      _extractFarmerId(data);
      if (accessToken != null) await saveTokens();
      dev.log('REGISTER → farmerId=$farmerId');
      return data;
    }

    final lower = r.body.toLowerCase();
    if (r.statusCode == 400 || r.statusCode == 409) {
      if (lower.contains('already') ||
          lower.contains('exist') ||
          lower.contains('unique') ||
          lower.contains('duplicate')) {
        final recovered = await _recoverRegistrationViaLogin(
          phoneNumber: phoneNumber,
          password: password,
        );
        if (recovered != null) return recovered;
      }
    }
    throw Exception('Registration failed (${r.statusCode}): ${r.body}');
  }

  static Future<Map<String, dynamic>?> _recoverRegistrationViaLogin({
    required String phoneNumber,
    required String password,
  }) async {
    for (var attempt = 0; attempt < 4; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(Duration(seconds: 2 * attempt));
      }
      try {
        final data = await login(
          phoneNumber: phoneNumber,
          password: password,
        ).timeout(const Duration(seconds: 45));
        dev.log('REGISTER recovered via login → farmerId=$farmerId');
        return data;
      } catch (e) {
        dev.log('REGISTER login recovery attempt ${attempt + 1} failed: $e');
      }
    }
    return null;
  }

  // ─────────────────────────────────────────────────────────────────
  // FARMER PROFILE  GET/PATCH /api/farmers/profile/
  // Per the Farmer Profile Photo API doc — the logged-in farmer's own
  // profile, including profile_picture_url for display (always show
  // that, never the bare profile_picture S3 key).
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>?> getFarmerProfile() async {
    final r = await _get('$baseUrl/api/farmers/profile/');
    if (r.statusCode != 200) return null;
    try {
      final j = jsonDecode(r.body);
      if (j is Map<String, dynamic> && j['data'] is Map) {
        return Map<String, dynamic>.from(j['data'] as Map);
      }
    } catch (_) {}
    return null;
  }

  /// Pass only the fields that changed, e.g. {'profile_picture': s3Key}.
  /// Returns the updated profile (same shape as getFarmerProfile) on
  /// success, or null on failure.
  static Future<Map<String, dynamic>?> updateFarmerProfile(
      Map<String, dynamic> fields) async {
    final r = await _patch('$baseUrl/api/farmers/profile/', fields);
    if (r.statusCode != 200) return null;
    try {
      final j = jsonDecode(r.body);
      if (j is Map<String, dynamic> && j['data'] is Map) {
        return Map<String, dynamic>.from(j['data'] as Map);
      }
    } catch (_) {}
    return null;
  }

  /// PATCH /api/farmers/profile/language/
  /// Body: `{ "language": "Marathi" }` (English language name).
  static Future<bool> updateFarmerLanguage(String language) async {
    final name = language.trim();
    if (name.isEmpty) return false;
    try {
      final r = await _patch(
        '$baseUrl/api/farmers/profile/language/',
        {'language': name},
      );
      return r.statusCode == 200 || r.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  // ─────────────────────────────────────────────────────────────────
  // FORGOT PASSWORD (Email Link)  POST /api/farmers/forgot-password/
  // NOTE: per the OTP spec, this exact endpoint IS the OTP-sending one —
  // "Email Link" in this comment is outdated. Functionally redundant with
  // forgotPasswordOtp below now; left in place rather than removed since
  // nothing currently calls either.
  // ─────────────────────────────────────────────────────────────────
  static Future<String> forgotPassword({required String email}) async {
    final r = await _post(
      '$baseUrl/api/farmers/forgot-password/',
      {'email': email},
    );
    if (r.statusCode == 200 || r.statusCode == 201) {
      final data = _safeJson(r.body);
      return data['message']?.toString() ??
          'If an account exists with this email, a reset link has been sent.';
    }
    final err = _safeJson(r.body);
    throw Exception(err['detail'] ?? err['message'] ?? 'Request failed (${r.statusCode})');
  }

  // ─────────────────────────────────────────────────────────────────
  // FORGOT PASSWORD — OTP flow  POST /api/farmers/forgot-password/
  // Spec: use exactly one of email or identifier (phone). OTP is always
  // emailed; identifier is only used to look the user up.
  // ─────────────────────────────────────────────────────────────────
  static String _otpErrorDetail(Map<String, dynamic> err, int statusCode) {
    if (err['detail'] != null) return err['detail'].toString();
    if (err['non_field_errors'] is List && (err['non_field_errors'] as List).isNotEmpty) {
      return (err['non_field_errors'] as List).join(', ');
    }
    return err['message']?.toString() ?? 'Request failed ($statusCode)';
  }

  static Future<String> forgotPasswordOtp({String? email, String? identifier}) async {
    assert(email != null || identifier != null, 'Provide exactly one of email or identifier');
    final body = <String, dynamic>{};
    if (email != null) body['email'] = email;
    if (identifier != null) body['identifier'] = identifier;

    final r = await _post('$baseUrl/api/farmers/forgot-password/', body);
    if (r.statusCode == 200 || r.statusCode == 201) {
      final data = _safeJson(r.body);
      return data['detail']?.toString() ??
          'A verification code has been sent to your email.';
    }
    throw Exception(_otpErrorDetail(_safeJson(r.body), r.statusCode));
  }

  // ─────────────────────────────────────────────────────────────────
  // VERIFY OTP  POST /api/farmers/verify-otp/
  // Does NOT change the password — only marks the OTP verified.
  // ─────────────────────────────────────────────────────────────────
  static Future<String> verifyPasswordOtp({
    String? email,
    String? identifier,
    required String otp,
  }) async {
    assert(email != null || identifier != null, 'Provide exactly one of email or identifier');
    final body = <String, dynamic>{'otp': otp};
    if (email != null) body['email'] = email;
    if (identifier != null) body['identifier'] = identifier;

    final r = await _post('$baseUrl/api/farmers/verify-otp/', body);
    if (r.statusCode == 200 || r.statusCode == 201) {
      final data = _safeJson(r.body);
      return data['detail']?.toString() ?? 'Code verified.';
    }
    throw Exception(_otpErrorDetail(_safeJson(r.body), r.statusCode));
  }

  // ─────────────────────────────────────────────────────────────────
  // RESET PASSWORD (Token) — old email-link flow, unrelated to OTP.
  // POST /api/farmers/reset-password/ — the spec explicitly warns this
  // same URL branches server-side on whether `token` is present, so
  // resetPasswordOtp below deliberately never sends one.
  // ─────────────────────────────────────────────────────────────────
  static Future<void> resetPassword({
    required String token,
    required String newPassword,
    String? uid,
  }) async {
    final body = <String, dynamic>{
      'token':        token,
      'new_password': newPassword,
    };
    if (uid != null) body['uid'] = uid;

    final r = await _post('$baseUrl/api/farmers/reset-password/', body);
    if (r.statusCode == 200 || r.statusCode == 201) return;
    throw Exception(_otpErrorDetail(_safeJson(r.body), r.statusCode));
  }

  // ─────────────────────────────────────────────────────────────────
  // RESET PASSWORD AFTER OTP  POST /api/farmers/reset-password/
  // Deliberately never sends `token` — that field routes to the old
  // email-link flow instead, per the spec's explicit warning.
  // ─────────────────────────────────────────────────────────────────
  static Future<void> resetPasswordOtp({
    String? email,
    String? identifier,
    required String newPassword,
  }) async {
    assert(email != null || identifier != null, 'Provide exactly one of email or identifier');
    final body = <String, dynamic>{'new_password': newPassword};
    if (email != null) body['email'] = email;
    if (identifier != null) body['identifier'] = identifier;

    final r = await _post('$baseUrl/api/farmers/reset-password/', body);
    if (r.statusCode == 200 || r.statusCode == 201) return;
    throw Exception(_otpErrorDetail(_safeJson(r.body), r.statusCode));
  }

  // ─────────────────────────────────────────────────────────────────
  // CREATE PLOT  POST /api/farmers/plots/
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> addPlot({
    required int    farmerId,
    required String name,
    required List<double> center,        // [lat, lng]
    required List<List<double>> polygon, // [[lat,lng], ...]
    Map<String, dynamic> soilDetails = const {},
    String? cropType,
    String? cropVariety,
    String? plantationDate,
    String? foundationPruningDate, // Grapes-only season anchor
    String? fruitPruningDate,      // Grapes-only season anchor
    String? irrigationType,
    /// Measure-tool plot area (equirectangular shoelace) — stored on the plot.
    String? areaLabel,
    double? areaM2,
    double? areaAcres,
    double? areaHectares,
    /// Crop layout spacing in metres (0 / null = backend or app crop default).
    double? rowSpacingM,
    double? plantSpacingM,
  }) async {
    // GeoJSON uses [lng, lat] order
    final locationGeoJson = {
      'type': 'Point',
      'coordinates': [center[1], center[0]],
    };

    List<List<double>> ring = polygon.map((p) => [p[1], p[0]]).toList();
    if (ring.isNotEmpty &&
        (ring.first[0] != ring.last[0] || ring.first[1] != ring.last[1])) {
      ring = [...ring, ring.first];
    }
    final boundaryGeoJson = {
      'type': 'Polygon',
      'coordinates': [ring],
    };

    final body = {
      'farmer_id': farmerId,
      'name':      name,
      'location':  locationGeoJson,
      'boundary':  boundaryGeoJson,
      'soil_details': soilDetails,
      // FIX: these were being collected on the registration form and
      // passed to the purely-local onComplete() callback for the
      // immediate on-screen FieldModel, but never actually sent to the
      // backend in this API call at all — meaning a farmer's crop type,
      // variety, plantation date, and irrigation type were silently
      // lost the moment the plot list was ever re-fetched from the
      // server (e.g. after logout/reinstall), even though they were
      // genuinely entered during registration.
      if (cropType != null && cropType.isNotEmpty) 'crop_type': cropType,
      if (cropVariety != null && cropVariety.isNotEmpty) 'crop_variety': cropVariety,
      if (plantationDate != null && plantationDate.isNotEmpty) 'plantation_date': plantationDate,
      if (foundationPruningDate != null && foundationPruningDate.isNotEmpty)
        'foundation_pruning_date': foundationPruningDate,
      if (fruitPruningDate != null && fruitPruningDate.isNotEmpty)
        'fruit_pruning_date': fruitPruningDate,
      if (irrigationType != null && irrigationType.isNotEmpty) 'irrigation_type': irrigationType,
      // Plot area from the same equirectangular + shoelace method as Measure → Area.
      if (areaLabel != null && areaLabel.isNotEmpty) 'area': areaLabel,
      if (areaM2 != null && areaM2 > 0) 'area_m2': areaM2,
      if (areaAcres != null && areaAcres > 0) 'area_acres': areaAcres,
      if (areaHectares != null && areaHectares > 0) 'area_hectares': areaHectares,
      if (rowSpacingM != null && rowSpacingM > 0) 'row_spacing_m': rowSpacingM,
      if (plantSpacingM != null && plantSpacingM > 0) 'plant_spacing_m': plantSpacingM,
    };

    dev.log('► ADD PLOT  body=${jsonEncode(body)}');
    // Called right after register on ngrok — allow a long wait.
    final r = await http.post(
      Uri.parse('$baseUrl/api/farmers/plots/'),
      headers: _authHeaders,
      body: jsonEncode(body),
    ).timeout(const Duration(seconds: 120));

    dev.log('◄ ADD PLOT ${r.statusCode}  ${r.body}');

    if (r.statusCode == 200 || r.statusCode == 201) {
      return _safeJson(r.body);
    }
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw Exception('Auth error — please login again');
    }
    throw Exception('addPlot failed (${r.statusCode}): ${r.body}');
  }

  // ─────────────────────────────────────────────────────────────────
  // UPDATE PLOT SOIL  PATCH /api/farmers/plots/{pk}/
  // ─────────────────────────────────────────────────────────────────
  static Future<bool> updatePlotSoil({
    required String plotId,
    required String soilType,
    required int sand, required int silt, required int clay,
  }) async {
    if (accessToken == null) return false;
    final url = '$baseUrl/api/farmers/plots/$plotId/';
    dev.log('► PATCH $url  soil=$soilType sand=$sand silt=$silt clay=$clay');
    try {
      final r = await http.patch(
        Uri.parse(url),
        headers: _authHeaders,
        body: jsonEncode({
          'soil_details': {
            'soil_type': soilType,
            'sand': sand,
            'silt': silt,
            'clay': clay,
          }
        }),
      ).timeout(const Duration(seconds: 15));
      dev.log('◄ ${r.statusCode} PATCH soil $url  ${r.body}');
      return r.statusCode >= 200 && r.statusCode < 300;
    } catch (e) {
      dev.log('updatePlotSoil error: $e');
      return false;
    }
  }

  /// PATCH /api/farmers/crops/{crop_id}/pruning-dates/
  ///
  /// Auth: farmer Bearer JWT via [_authHeaders].
  /// Body: only changed keys among `foundation_pruning_date` /
  /// `fruit_pruning_date`, each as `YYYY-MM-DD` or JSON `null` to clear.
  static Future<bool> updateCropPruningDates({
    required String cropId,
    required Map<String, String?> changes,
  }) async {
    final id = cropId.trim();
    if (id.isEmpty) {
      dev.log('updateCropPruningDates: empty cropId — aborting');
      return false;
    }
    if (accessToken == null || accessToken!.isEmpty) {
      dev.log('updateCropPruningDates: no farmer Bearer token — aborting');
      return false;
    }

    const allowedFields = {
      'foundation_pruning_date',
      'fruit_pruning_date',
    };
    // Keep null values in the map so jsonEncode emits `"field": null`
    // (clear). Do not omit keys that the caller explicitly changed.
    final body = <String, dynamic>{};
    for (final entry in changes.entries) {
      if (!allowedFields.contains(entry.key)) continue;
      final value = entry.value;
      if (value != null && value.trim().isEmpty) {
        body[entry.key] = null;
      } else {
        body[entry.key] = value;
      }
    }
    if (body.isEmpty) return true;

    final url = '$baseUrl/api/farmers/crops/${Uri.encodeComponent(id)}/pruning-dates/';
    final encoded = jsonEncode(body);
    try {
      dev.log('► PATCH pruning-dates crop=$id body=$encoded');
      final response = await _patch(url, body)
          .timeout(const Duration(seconds: 20));
      dev.log(
          '◄ PATCH pruning-dates ${response.statusCode} crop=$id ${response.body}');
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      dev.log('updateCropPruningDates failed for crop $id: $e');
      return false;
    }
  }

  // ─────────────────────────────────────────────────────────────────
  // LIST PLOTS  GET /api/farmers/plots/list/
  // The server uses JWT auth to return only the logged-in farmer's plots.
  // We trust the server's filtering — no client-side filter needed.
  // ─────────────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> getPlots() async {
    if (accessToken == null) return [];

    final endpoints = [
      '$baseUrl/api/farmers/plots/list/',
      '$baseUrl/api/farmers/plots/',
    ];

    for (final url in endpoints) {
      try {
        final r = await _get(url);
        dev.log('getPlots $url → ${r.statusCode}');
        dev.log('getPlots body: ${r.body.length > 400 ? r.body.substring(0, 400) : r.body}');

        if (r.statusCode == 200) {
          final plots = _parseList(r.body);
          dev.log('getPlots: ${plots.length} plots returned by server');

          // TRUST JWT AUTH — server already filters by logged-in farmer.
          // Never discard plots based on farmer_id mismatch on client side.
          // The JWT token guarantees these belong to the current user.
          if (plots.isNotEmpty) return plots;
        }
      } catch (e) {
        dev.log('getPlots error for $url: $e');
      }
    }
    return [];
  }

  // ─────────────────────────────────────────────────────────────────
  // ─────────────────────────────────────────────────────────────────
  // FIELD MARKERS (well, pump, tree, problem spot, etc.)
  // CREATE  POST   /api/farmers/plots/{plot_id}/markers/
  // LIST    GET    /api/farmers/plots/{plot_id}/markers/
  // UPDATE  PATCH  /api/farmers/plots/{plot_id}/markers/{id}/
  // No DELETE endpoint exists yet — see FieldMarkerService for how
  // removal is handled without one.
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>?> createFieldMarker({
    required String plotId,
    required String markerType,
    required double lat,
    required double lng,
    String title = '',
    String description = '',
  }) async {
    if (accessToken == null || farmerId == null) return null;
    final url = '$baseUrl/api/farmers/plots/$plotId/markers/';
    dev.log('► POST $url  type=$markerType');
    try {
      final r = await http.post(
        Uri.parse(url),
        headers: _authHeaders,
        body: jsonEncode({
          'farmId': farmerId,
          'markerType': markerType,
          'latitude': lat,
          'longitude': lng,
          'title': title,
          'description': description,
        }),
      ).timeout(const Duration(seconds: 15));
      dev.log('◄ ${r.statusCode} POST $url  ${r.body}');
      if (r.statusCode >= 200 && r.statusCode < 300) {
        return jsonDecode(r.body) as Map<String, dynamic>;
      }
      return null;
    } catch (e) {
      dev.log('createFieldMarker error: $e');
      return null;
    }
  }

  static Future<List<Map<String, dynamic>>?> listFieldMarkers(String plotId) async {
    if (accessToken == null) return null;
    final url = '$baseUrl/api/farmers/plots/$plotId/markers/';
    dev.log('► GET $url');
    try {
      final r = await http.get(Uri.parse(url), headers: _authHeaders)
          .timeout(const Duration(seconds: 15));
      dev.log('◄ ${r.statusCode} GET $url');
      if (r.statusCode >= 200 && r.statusCode < 300) {
        final decoded = jsonDecode(r.body) as List;
        return decoded.cast<Map<String, dynamic>>();
      }
      return null;
    } catch (e) {
      dev.log('listFieldMarkers error: $e');
      return null;
    }
  }

  static Future<bool> updateFieldMarker({
    required String plotId,
    required String markerId,
    String? markerType,
    double? lat,
    double? lng,
    String? title,
    String? description,
  }) async {
    if (accessToken == null) return false;
    final url = '$baseUrl/api/farmers/plots/$plotId/markers/$markerId/';
    final body = <String, dynamic>{};
    if (markerType  != null) body['markerType']  = markerType;
    if (lat         != null) body['latitude']    = lat;
    if (lng         != null) body['longitude']   = lng;
    if (title       != null) body['title']       = title;
    if (description != null) body['description'] = description;
    if (body.isEmpty) return true; // nothing to change
    dev.log('► PATCH $url  $body');
    try {
      final r = await http.patch(Uri.parse(url), headers: _authHeaders, body: jsonEncode(body))
          .timeout(const Duration(seconds: 15));
      dev.log('◄ ${r.statusCode} PATCH $url  ${r.body}');
      return r.statusCode >= 200 && r.statusCode < 300;
    } catch (e) {
      dev.log('updateFieldMarker error: $e');
      return false;
    }
  }

  // ─────────────────────────────────────────────────────────────────
  // DELETE PLOT  DELETE /api/farmers/plots/{pk}/
  // ─────────────────────────────────────────────────────────────────
  static Future<bool> deletePlot(String plotId) async {
    if (accessToken == null) return false;
    final url = '$baseUrl/api/farmers/plots/$plotId/';
    dev.log('► DELETE $url');
    try {
      final r = await http.delete(
        Uri.parse(url),
        headers: _authHeaders,
      ).timeout(const Duration(seconds: 15));
      dev.log('◄ ${r.statusCode} DELETE $url');
      // 204 No Content = success for DELETE
      return r.statusCode >= 200 && r.statusCode < 300;
    } catch (e) {
      dev.log('deletePlot error: $e');
      return false;
    }
  }

  // ─────────────────────────────────────────────────────────────────
  // RENAME PLOT  PUT /api/farmers/plots/{pk}/
  // Server returns 405 on PATCH and GET — only PUT is allowed.
  // We build the full required body from the local FieldModel so no
  // prior GET is needed.
  // Required fields: farmer_id, name, location (GeoJSON Point), boundary (GeoJSON Polygon)
  // ─────────────────────────────────────────────────────────────────
  static Future<bool> renamePlot(
    String plotId,
    String newName, {
    required List<double> center,        // [lat, lng]
    required List<List<double>> polygon, // [[lat, lng], ...]
    String? areaLabel,
    double? areaM2,
    double? areaAcres,
    double? areaHectares,
  }) async {
    if (accessToken == null) {
      dev.log('renamePlot: no accessToken — aborting');
      return false;
    }
    if (farmerId == null) {
      dev.log('renamePlot: no farmerId — aborting');
      return false;
    }

    final url = '$baseUrl/api/farmers/plots/$plotId/';

    // Build GeoJSON location (Point) — server expects [lng, lat]
    final locationGeoJson = {
      'type': 'Point',
      'coordinates': [center[1], center[0]],
    };

    // Build GeoJSON boundary (Polygon) — server expects [lng, lat] and closed ring
    List<List<double>> ring = polygon.map((p) => [p[1], p[0]]).toList();
    if (ring.isNotEmpty &&
        (ring.first[0] != ring.last[0] || ring.first[1] != ring.last[1])) {
      ring = [...ring, ring.first];
    }
    final boundaryGeoJson = {
      'type': 'Polygon',
      'coordinates': [ring],
    };

    final body = jsonEncode({
      'farmer_id': farmerId,
      'name':      newName,
      'location':  locationGeoJson,
      'boundary':  boundaryGeoJson,
      if (areaLabel != null && areaLabel.isNotEmpty) 'area': areaLabel,
      if (areaM2 != null && areaM2 > 0) 'area_m2': areaM2,
      if (areaAcres != null && areaAcres > 0) 'area_acres': areaAcres,
      if (areaHectares != null && areaHectares > 0) 'area_hectares': areaHectares,
    });

    dev.log('► PUT $url  body=$body');
    try {
      var r = await http.put(
        Uri.parse(url),
        headers: _authHeaders,
        body: body,
      ).timeout(const Duration(seconds: 15));
      dev.log('◄ ${r.statusCode} PUT $url  resp=${r.body}');

      // Token expired — refresh and retry once
      if (r.statusCode == 401) {
        await refreshAccessToken();
        r = await http.put(
          Uri.parse(url),
          headers: _authHeaders,
          body: body,
        ).timeout(const Duration(seconds: 15));
        dev.log('◄ ${r.statusCode} PUT retry after token refresh');
      }

      if (r.statusCode >= 200 && r.statusCode < 300) return true;
      dev.log('renamePlot failed: ${r.statusCode}  ${r.body}');
      return false;
    } catch (e) {
      dev.log('renamePlot error: $e');
      return false;
    }
  }

  // ─────────────────────────────────────────────────────────────────
  // FACE ENROLL  POST /api/farmers/face/enroll/
  // Requires JWT auth (farmer must be logged in).
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> faceEnroll({
    required List<double> embedding,
    String? imageBase64,
  }) async {
    if (accessToken == null) throw Exception('Not logged in');
    final body = <String, dynamic>{'embedding': embedding};
    if (imageBase64 != null) body['image_base64'] = imageBase64;

    final r = await http.post(
      Uri.parse('$baseUrl/api/farmers/face/enroll/'),
      headers: _authHeaders,
      body: jsonEncode(body),
    ).timeout(const Duration(seconds: 25));

    dev.log('◄ ${r.statusCode} faceEnroll');
    if (r.statusCode == 200 || r.statusCode == 201) {
      return jsonDecode(r.body) as Map<String, dynamic>;
    }
    final err = _safeJson(r.body);
    throw Exception(err['detail'] ?? err['error'] ?? 'Enroll failed (${r.statusCode})');
  }

  // ─────────────────────────────────────────────────────────────────
  // FACE VERIFY  POST /api/farmers/face/verify/
  // Requires JWT auth.
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> faceVerify({
    required List<double> embedding,
  }) async {
    if (accessToken == null) throw Exception('Not logged in');

    final r = await http.post(
      Uri.parse('$baseUrl/api/farmers/face/verify/'),
      headers: _authHeaders,
      body: jsonEncode({'embedding': embedding}),
    ).timeout(const Duration(seconds: 20));

    dev.log('◄ ${r.statusCode} faceVerify');
    if (r.statusCode == 200) return jsonDecode(r.body) as Map<String, dynamic>;
    final err = _safeJson(r.body);
    throw Exception(err['detail'] ?? err['error'] ?? 'Verify failed (${r.statusCode})');
  }

  // ─────────────────────────────────────────────────────────────────
  // FACE LOGIN (Phone + Face)  POST /api/farmers/face/login/
  // No auth required.
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> faceLogin({
    required String phoneNumber,
    required List<double> embedding,
  }) async {
    final r = await http.post(
      Uri.parse('$baseUrl/api/farmers/face/login/'),
      headers: _headers,
      body: jsonEncode({
        'phone_number': phoneNumber,
        'embedding':    embedding,
      }),
    ).timeout(const Duration(seconds: 20));

    dev.log('◄ ${r.statusCode} faceLogin');
    if (r.statusCode == 200) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      accessToken  = data['access']  as String?;
      refreshToken = data['refresh'] as String?;
      if (accessToken != null) await saveTokens();
      _extractFarmerId(data);
      return data;
    }
    final err = _safeJson(r.body);
    throw Exception(err['detail'] ?? err['error'] ?? 'Face login failed (${r.statusCode})');
  }

  // ─────────────────────────────────────────────────────────────────
  // FACE IDENTIFY LOGIN (Face Only)  POST /api/farmers/face/login/identify/
  // No auth required — finds best matching profile, returns JWT tokens.
  // ─────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>> faceIdentifyLogin({
    required List<double> embedding,
  }) async {
    final r = await http.post(
      Uri.parse('$baseUrl/api/farmers/face/login/identify/'),
      headers: _headers,
      body: jsonEncode({'embedding': embedding}),
    ).timeout(const Duration(seconds: 20));

    dev.log('◄ ${r.statusCode} faceIdentifyLogin');
    if (r.statusCode == 200) {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      accessToken  = data['access']  as String?;
      refreshToken = data['refresh'] as String?;
      if (accessToken != null) await saveTokens();
      _extractFarmerId(data);
      return data;
    }
    final err = _safeJson(r.body);
    throw Exception(err['detail'] ?? err['error'] ??
        'Face identify login failed (${r.statusCode})');
  }

  // ─────────────────────────────────────────────────────────────────
  // HELPERS
  // ─────────────────────────────────────────────────────────────────
  static List<Map<String, dynamic>> _parseList(String body) {
    try {
      final data = jsonDecode(body);
      if (data is List) return data.cast<Map<String, dynamic>>();
      if (data is Map) {
        for (final key in ['results', 'plots', 'data', 'fields', 'list']) {
          if (data[key] is List) {
            return (data[key] as List).cast<Map<String, dynamic>>();
          }
        }
      }
    } catch (_) {}
    return [];
  }

  static void _extractFarmerId(Map<String, dynamic> data) {
    dev.log('_extractFarmerId keys: ${data.keys.toList()}');
    final user   = data['user']   is Map ? data['user']   as Map : null;
    final farmer = data['farmer'] is Map ? data['farmer'] as Map : null;
    if (user   != null) dev.log('  user   keys: ${user.keys.toList()}');
    if (farmer != null) dev.log('  farmer keys: ${farmer.keys.toList()}');

    final candidates = [
      data['farmer_id'],
      farmer?['id'],
      farmer?['farmer_id'],
      user?['farmer_id'],
      user?['id'],
      data['id'],
    ];

    for (final c in candidates) {
      if (c != null && c is! Map && c is! List) {
        final parsed = c is int ? c : int.tryParse(c.toString());
        if (parsed != null && parsed > 0) {
          farmerId = parsed;
          saveFarmerId(parsed);
          dev.log('_extractFarmerId → $farmerId');
          return;
        }
      }
    }

    final rawFarmer = data['farmer'];
    if (rawFarmer is int && rawFarmer > 0) {
      farmerId = rawFarmer;
      saveFarmerId(rawFarmer);
    } else if (rawFarmer is String) {
      final p = int.tryParse(rawFarmer);
      if (p != null && p > 0) {
        farmerId = p;
        saveFarmerId(p);
      }
    }
  }

  static Map<String, dynamic> _safeJson(String body) {
    try { return jsonDecode(body) as Map<String, dynamic>; } catch (_) { return {}; }
  }

  static void diagnoseLoginResponse() {
    dev.log('═══ AUTH RESPONSE ═══');
    dev.log('farmerId=$farmerId  token=${accessToken != null}');
    dev.log('keys=${lastAuthResponse.keys.toList()}');
    dev.log('═════════════════════');
  }

  /// GET /api/farmers/warehouse/available-racks/ — empty racks for farmers
  static Future<List<Map<String, dynamic>>> getAvailableRacks() async {
    final r = await _get('$baseUrl/api/farmers/warehouse/available-racks/');
    final body = r.body.trim();
    if (body.startsWith('<') || body.startsWith('<!')) {
      throw Exception('Server error (HTTP ${r.statusCode})');
    }
    if (r.statusCode == 401) {
      throw Exception('Please login as a farmer to view available racks');
    }
    if (r.statusCode != 200) {
      throw Exception('HTTP ${r.statusCode}');
    }
    final j = normalizeEnvelope(jsonDecode(body));
    if (j is Map && j['data'] is List) {
      return (j['data'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    if (j is List) {
      return j.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  /// POST/GET /api/farmers/farmer/rack-bookings/
  /// Request:  { "rack_id": 1, "farmer_note": "Need storage for 5 tons" }
  /// Response: { "success": true, "message": "...", "data": { ... } }
  static const _farmerRackBookingsUrl =
      '/api/farmers/farmer/rack-bookings/';

  /// Reads rack primary key from available-racks list item.
  static int? resolveRackId(Map<String, dynamic> rack) {
    for (final key in ['id', 'rack_id']) {
      final v = rack[key];
      if (v is int) return v;
      if (v is num) return v.toInt();
      final parsed = int.tryParse(v?.toString() ?? '');
      if (parsed != null) return parsed;
    }
    return null;
  }

  static String? _apiMessageFromBody(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        final msg = j['message'] ?? j['detail'] ?? j['error'];
        if (msg != null) return msg.toString();
      }
    } catch (_) {}
    return null;
  }

  static Map<String, dynamic> _parseFarmerRackJson(http.Response r) {
    final body = r.body.trim();
    if (body.isEmpty) {
      throw Exception('Empty response from server (HTTP ${r.statusCode})');
    }
    if (body.startsWith('<') || body.startsWith('<!')) {
      throw Exception(
        'Server error (HTTP ${r.statusCode}). Backend returned HTML instead of JSON.',
      );
    }
    try {
      final j = jsonDecode(body);
      if (j is! Map<String, dynamic>) {
        throw Exception('Unexpected response format (HTTP ${r.statusCode})');
      }
      if (r.statusCode >= 400) {
        dev.log('rack-bookings error ${r.statusCode}: $body');
        // The vehicle-booking endpoints report failures under "error"
        // (single problem) or "errors" (field validation) — not "message" —
        // so all four keys are checked, and nested maps are made readable.
        final msg = flattenServerMessage(
            j['message'] ?? j['detail'] ?? j['error'] ?? j['errors']);
        if (r.statusCode >= 500) {
          throw Exception(
            msg.isNotEmpty
                ? msg
                : 'Server error (HTTP ${r.statusCode}). '
                    'Booking could not be created — backend issue. '
                    'Try again or contact support.',
          );
        }
        throw ServerMessageException(
          msg.isNotEmpty ? msg : 'Request failed (HTTP ${r.statusCode})',
          r.statusCode,
        );
      }
      return normalizeEnvelope(j) as Map<String, dynamic>;
    } on FormatException {
      final hint = _apiMessageFromBody(body);
      throw Exception(
        hint ?? 'Invalid server response (HTTP ${r.statusCode})',
      );
    }
  }

  static void _assertApiSuccess(Map<String, dynamic> j) {
    if (j['success'] == false) {
      final msg = flattenServerMessage(
          j['message'] ?? j['error'] ?? j['errors'] ?? j['detail']);
      throw ServerMessageException(msg.isNotEmpty ? msg : 'Request failed');
    }
  }

  /// GET /api/farmers/farmer/rack-bookings/ — farmer's own rack booking requests
  static Future<List<Map<String, dynamic>>> getFarmerRackBookings() async {
    if (accessToken == null) {
      throw Exception('Please login as a farmer to view your requests');
    }

    final url = '$baseUrl$_farmerRackBookingsUrl';
    dev.log('► GET $url');
    var r = await http
        .get(Uri.parse(url), headers: _authHeaders)
        .timeout(const Duration(seconds: 20));
    dev.log('◄ ${r.statusCode} GET $url');
    if (r.statusCode == 401 && !url.contains('token/refresh')) {
      try {
        await refreshAccessToken();
        r = await http
            .get(Uri.parse(url), headers: _authHeaders)
            .timeout(const Duration(seconds: 20));
        dev.log('◄ ${r.statusCode} GET $url (after refresh)');
      } catch (e) {
        dev.log('auto-refresh failed: $e');
      }
    }
    if (r.statusCode == 401) {
      throw Exception('Please login as a farmer to view your requests');
    }
    final j = _parseFarmerRackJson(r);
    _assertApiSuccess(j);
    final data = j['data'];
    if (data is List) {
      return data
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    return [];
  }

  /// POST /api/farmers/farmer/rack-bookings/ — submit new booking only
  static Future<Map<String, dynamic>> createRackBooking({
    required int rackId,
    required String batchId,
    String farmerNote = '',
  }) async {
    if (accessToken == null) {
      throw Exception('Please login as a farmer to request a rack');
    }
    final url = '$baseUrl$_farmerRackBookingsUrl';
    final payload = {
      'rack_id': rackId,
      'farmer_note': farmerNote,
      'batch_id': _canonicalBatchId(batchId),
    };
    dev.log('► POST $url body=$payload');
    var r = await http
        .post(
          Uri.parse(url),
          headers: _authHeaders,
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 20));
    dev.log('◄ ${r.statusCode} POST $url body=${r.body}');
    if (r.statusCode == 401 &&
        !url.contains('token/refresh') &&
        !url.contains('login')) {
      try {
        await refreshAccessToken();
        r = await http
            .post(
              Uri.parse(url),
              headers: _authHeaders,
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 20));
        dev.log('◄ ${r.statusCode} POST $url (after refresh)');
      } catch (e) {
        dev.log('auto-refresh failed: $e');
      }
    }
    if (r.statusCode == 401) {
      throw Exception('Session expired. Please login again.');
    }
    final j = _parseFarmerRackJson(r);
    _assertApiSuccess(j);
    return j;
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  VEHICLE BOOKING FLOW (farmer side) — uses the farmer access token
  // ═══════════════════════════════════════════════════════════════════════

  /// GET /api/farmers/warehouse-vehicles/ — vehicles available to book
  static Future<List<Map<String, dynamic>>> getAvailableVehicles() {
    final activeRequest = _availableVehiclesInFlight;
    if (activeRequest != null) return activeRequest;
    final request = _fetchAvailableVehicles();
    _availableVehiclesInFlight = request;
    return request.whenComplete(() {
      if (identical(_availableVehiclesInFlight, request)) {
        _availableVehiclesInFlight = null;
      }
    });
  }

  static Future<List<Map<String, dynamic>>> _fetchAvailableVehicles() async {
    final combined = await _fetchFarmerVehicleFeed(
        '/api/farmers/warehouse-vehicles/');
    if (combined.isNotEmpty) return combined;

    // The transport-only endpoint remains available during backend rollout.
    // Use it only when the combined feed is empty, avoiding a second request
    // on normal loads while still showing published driver vehicles.
    try {
      final transport = await getAvailableTransportVehicles();
      return transport.map((vehicle) => {
        ...vehicle,
        'asset_type': vehicle['asset_type'] ?? 'transport',
        if (vehicle['asset_id'] == null && vehicle['id'] != null)
          'asset_id': vehicle['id'],
      }).toList();
    } catch (_) {
      return combined;
    }
  }

  /// GET /api/farmers/transport-vehicles/ — farmer-visible transport vehicles.
  static Future<List<Map<String, dynamic>>> getAvailableTransportVehicles() =>
      _fetchFarmerVehicleFeed('/api/farmers/transport-vehicles/');

  /// GET /api/farmers/transport-directory/transport/{id}/
  /// Public directory detail for a specific transport partner/vehicle.
  static Future<Map<String, dynamic>> getTransportDirectoryVehicle(int id) async {
    if (id <= 0) throw ArgumentError.value(id, 'id', 'Must be positive');
    final response = await http.get(
      Uri.parse('$baseUrl/api/farmers/transport-directory/transport/$id/'),
      headers: _authHeaders,
    ).timeout(const Duration(seconds: 20));
    dynamic decoded;
    try { decoded = jsonDecode(response.body); } catch (_) { decoded = null; }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map
          ? (decoded['error'] ?? decoded['detail'] ?? decoded['message'])?.toString()
          : null;
      throw Exception(message?.isNotEmpty == true
          ? message
          : 'Could not load transport details (HTTP ${response.statusCode}).');
    }
    if (decoded is! Map) {
      throw Exception('Transport detail returned an unexpected response format.');
    }
    dynamic data = decoded['data'] ?? decoded['transport'] ?? decoded['vehicle'] ?? decoded;
    if (data is Map && data['transport'] is Map) data = data['transport'];
    if (data is Map && data['vehicle'] is Map) data = data['vehicle'];
    if (data is! Map) {
      throw Exception('Transport detail returned an unexpected response format.');
    }
    return Map<String, dynamic>.from(data);
  }

  static Future<List<Map<String, dynamic>>> _fetchFarmerVehicleFeed(
      String route) async {
    var response = await http.get(Uri.parse('$baseUrl$route'),
        headers: _authHeaders).timeout(const Duration(seconds: 20));
    if (response.statusCode == 401) {
      await refreshAccessToken();
      response = await http.get(Uri.parse('$baseUrl$route'),
          headers: _authHeaders).timeout(const Duration(seconds: 20));
    }
    dynamic decoded;
    try { decoded = jsonDecode(response.body); } catch (_) { decoded = null; }
    if (response.statusCode == 401) {
      throw Exception('Please login as a farmer to view available vehicles');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map
          ? (decoded['error'] ?? decoded['detail'] ?? decoded['message'])?.toString()
          : null;
      throw Exception(message?.isNotEmpty == true
          ? message
          : 'Could not load available vehicles (HTTP ${response.statusCode}).');
    }
    if (decoded == null) throw Exception('Vehicle list returned an unreadable response.');

    dynamic rows = normalizeEnvelope(decoded);
    if (rows is Map) {
      rows = rows['data'] ?? rows['results'] ?? rows['vehicles'] ?? rows['items'];
      if (rows is Map) {
        rows = rows['data'] ?? rows['results'] ?? rows['vehicles'] ?? rows['items'];
      }
    }
    if (rows is List) {
      return rows.whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item)).toList();
    }
    if (rows == null) throw Exception('Vehicle list returned an unexpected response format.');
    return [];
  }

  /// POST /api/farmers/vehicle-bookings/ — farmer books a warehouse vehicle
  /// Extended for the quotation workflow: `crop_name`/`distance_km` optional.
  /// `batchId` is the stable crop journey identifier returned by the batch API.
  static Future<Map<String, dynamic>> createVehicleBooking({
    required String assetType,    // "warehouse"
    required int assetId,
    required String vehicleNumber,
    required String bookingDate,  // "2026-06-25"
    required String startTime,    // "10:00:00"
    required String endTime,      // "12:00:00"
    required String batchId,
    String farmerNote = '',
    String? cropName,
    double? distanceKm,
    String? pickupLocation,
    String? destinationLocation,
  }) async {
    if (accessToken == null) {
      throw Exception('Please login as a farmer to book a vehicle');
    }
    final url = '$baseUrl/api/farmers/vehicle-bookings/';
    Map<String, dynamic> payload() => {
      'asset_type':    assetType,
      'asset_id':      assetId,
      'booking_date':  bookingDate,
      'start_time':    startTime,
      'end_time':      endTime,
      'vehicle_number': vehicleNumber,
      if (farmerNote.isNotEmpty) 'farmer_note': farmerNote,
      if (cropName != null && cropName.isNotEmpty) 'crop_name': cropName,
      if (distanceKm != null) 'distance_km': distanceKm,
      if (pickupLocation != null && pickupLocation.trim().isNotEmpty)
        'pickup_location': pickupLocation.trim(),
      if (destinationLocation != null && destinationLocation.trim().isNotEmpty)
        'destination_location': destinationLocation.trim(),
      'batch_id': _canonicalBatchId(batchId),
    };
    var r = await http
        .post(Uri.parse(url), headers: _authHeaders, body: jsonEncode(payload()))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode == 401) {
      try {
        await refreshAccessToken();
        r = await http
            .post(Uri.parse(url), headers: _authHeaders, body: jsonEncode(payload()))
            .timeout(const Duration(seconds: 20));
      } catch (_) {}
    }
    final j = _parseFarmerRackJson(r);
    _assertApiSuccess(j);
    return j;
  }

  /// GET /api/farmers/vehicle-bookings/ — farmer's own vehicle booking requests
  static Future<List<Map<String, dynamic>>> getFarmerVehicleBookings() async {
    if (accessToken == null) {
      throw Exception('Please login as a farmer to view your requests');
    }
    final url = '$baseUrl/api/farmers/vehicle-bookings/';
    var r = await http
        .get(Uri.parse(url), headers: _authHeaders)
        .timeout(const Duration(seconds: 20));
    if (r.statusCode == 401) {
      try {
        await refreshAccessToken();
        r = await http
            .get(Uri.parse(url), headers: _authHeaders)
            .timeout(const Duration(seconds: 20));
      } catch (_) {}
    }
    final j = _parseFarmerRackJson(r);
    _assertApiSuccess(j);
    final data = j['data'];
    return data is List
        ? data.map((e) => Map<String, dynamic>.from(e as Map)).toList()
        : <Map<String, dynamic>>[];
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  NEW ENDPOINTS — Warehouse workflow (deployed 06/07/26)
  // ═══════════════════════════════════════════════════════════════════════

  /// GET /api/farmers/warehouse/list/  — public, no auth required
  /// Returns all registered warehouses with pricing fields.
  /// API doc §1.1
  static Future<List<Map<String,dynamic>>> getWarehouseList({String? search}) async {
    final q   = (search ?? '').trim();
    final url = '$baseUrl/api/farmers/warehouse/list/'
        '${q.isNotEmpty ? '?search=${Uri.encodeQueryComponent(q)}' : ''}';
    final hdrs = <String,String>{
      ..._headers,
      if (accessToken != null) 'Authorization': 'Bearer $accessToken',
    };
    final r = await http.get(Uri.parse(url), headers: hdrs)
        .timeout(const Duration(seconds: 15));
    return _parseNewList(r);
  }

  /// GET /api/farmers/warehouse/<id>/profile/  — API doc §1.2
  static Future<Map<String,dynamic>> getWarehouseProfile(int id) async {
    final r = await _get('$baseUrl/api/farmers/warehouse/$id/profile/');
    return _parseNewMap(r);
  }

  /// GET /api/farmers/warehouse/<id>/racks/  — API doc §1.3
  static Future<List<Map<String,dynamic>>> getWarehouseRacks(int id) async {
    final r = await _get('$baseUrl/api/farmers/warehouse/$id/racks/');
    return _parseNewList(r);
  }

  /// GET /api/farmers/warehouse/<id>/vehicles/  — API doc §1.4
  static Future<List<Map<String,dynamic>>> getWarehouseVehicles(int id) async {
    final r = await _get('$baseUrl/api/farmers/warehouse/$id/vehicles/');
    return _parseNewList(r);
  }

  /// GET /api/farmers/my-bookings/  — unified rack+vehicle for farmer, API doc §3.1
  static Future<List<Map<String,dynamic>>> getMyBookings() async {
    final r = await _get('$baseUrl/api/farmers/my-bookings/');
    final rows = _parseNewList(r);
    await Future.wait(rows.map((row) => _repairBookingBatch(row, warehouse: false)));
    return rows;
  }

  static Future<void> _repairBookingBatch(Map<String,dynamic> row, {required bool warehouse}) async {
    final batch = (row['batch_id'] ?? '').toString().trim();
    if (batch.isNotEmpty) return;
    final kind = (row['type'] ?? row['_kind'] ?? '').toString().toLowerCase();
    if (!warehouse && kind.contains('vehicle')) return;
    final rawCropId = row['farmer_crop_id'] ?? row['crop_id'] ??
        (row['farmer_crop'] is Map ? row['farmer_crop']['id'] : null) ??
        (row['crop'] is Map ? row['crop']['id'] : null);
    final cropId = int.tryParse(rawCropId?.toString() ?? '');
    final bookingId = int.tryParse((row['id'] ?? row['booking_id'] ?? '').toString());
    if (cropId == null || cropId <= 0 || bookingId == null) return;
    final batchId = 'CROP-$cropId';
    try {
      if (warehouse) {
        await linkWarehouseBookingBatch(bookingId: bookingId, batchId: batchId);
      } else {
        await linkRackBookingBatch(bookingId: bookingId, batchId: batchId);
      }
      row['batch_id'] = batchId;
    } catch (e) {
      dev.log('Could not backfill batch for booking $bookingId: $e');
    }
  }

  /// POST /api/farmers/farmer/rack-bookings/  — enhanced with pricing fields, API doc §4.1
  /// Extended for the quotation workflow (Quotation API doc, Step 1): adds
  /// `crop_name`, `distance_km`, `cold_storage`. All new fields optional so
  /// older callers keep working.
  /// `batchId` links the rack booking to the farmer's persistent crop batch.
  static Future<Map<String,dynamic>> createRackBookingV2({
    required int    rackId,
    required String batchId,
    String          farmerNote    = '',
    String?         cropName,
    double?         quantityTons,
    String?         startDate,   // "yyyy-MM-dd"
    String?         endDate,     // "yyyy-MM-dd"
    double?         distanceKm,
    bool?           coldStorage,
    double?         estimatedPrice,
  }) async {
    // Field shapes match the backend serializer exactly (verified against
    // WarehouseRackBookingCreateSerializer): quantity_tons is a 2-decimal
    // number, distance_km a WHOLE number. Raw Dart doubles are not safe
    // here — a fractional distance, or float noise like 53.99999999999999,
    // makes the server answer 400 and the request never reaches the
    // warehouse.
    //
    // `estimatedPrice` is deliberately NOT sent. The server ignores it and
    // always computes its own (see the serializer comment), but it still
    // validates it as a 2-decimal number — so sending the app's own
    // rate*tons*days estimate only ever caused rejections. The parameter
    // is kept so existing callers still compile.
    final body = <String,dynamic>{
      'rack_id':     rackId,
      'farmer_note': farmerNote,
      if (cropName       != null && cropName.isNotEmpty) 'crop_name': cropName,
      if (quantityTons   != null) 'quantity_tons':    double.parse(quantityTons.toStringAsFixed(2)),
      if (startDate      != null) 'start_date':       startDate,
      if (endDate        != null) 'end_date':         endDate,
      if (distanceKm     != null) 'distance_km':      distanceKm.round(),
      if (coldStorage    != null) 'cold_storage':     coldStorage,
      'batch_id': _canonicalBatchId(batchId),
    };
    Future<http.Response> send() => http.post(
      Uri.parse('$baseUrl/api/farmers/farmer/rack-bookings/'),
      headers: _authHeaders, body: jsonEncode(body),
    ).timeout(const Duration(seconds: 20));

    var r = await send();

    // When distance_km is present the server also prices the booking, and it
    // refuses the whole request if THIS WAREHOUSE has not finished its own
    // pricing setup (no pricing saved, or no distance slab covers the
    // distance). That is the warehouse's configuration gap, not something
    // the farmer did wrong, and the quotation flow does not need a computed
    // price (the warehouse sends its own quote). So retry once without
    // distance_km and carry the distance in the note instead, so the
    // warehouse still sees it. Real business rules (minimum days, maximum
    // distance, quota) are NOT retried — those are shown to the farmer.
    if (body.containsKey('distance_km') && _isWarehousePricingGap(r)) {
      final km = body.remove('distance_km');
      final note = (body['farmer_note'] ?? '').toString().trim();
      body['farmer_note'] = [
        if (note.isNotEmpty) note,
        'Distance from farm: $km km',
      ].join(' | ');
      r = await send();
    }
    return _parseNewMap(r);
  }

  /// True for the two server refusals that mean "this warehouse's pricing
  /// is not set up" rather than "your request is invalid".
  static bool _isWarehousePricingGap(http.Response r) {
    if (r.statusCode != 400) return false;
    return r.body.contains('Warehouse pricing is not configured') ||
        r.body.contains('No distance slab matches');
  }

  static String _canonicalBatchId(String value) {
    final id = value.trim();
    return RegExp(r'^\d+$').hasMatch(id) ? 'CROP-$id' : id;
  }

  /// Link an older farmer rack booking to its crop journey batch.
  static Future<Map<String,dynamic>> linkRackBookingBatch({required int bookingId, required String batchId}) async {
    final r = await http.patch(
      Uri.parse('$baseUrl/api/farmers/farmer/rack-bookings/$bookingId/batch/'),
      headers: _authHeaders,
      body: jsonEncode({'batch_id': _canonicalBatchId(batchId)}),
    ).timeout(const Duration(seconds: 20));
    final j = _parseFarmerRackJson(r);
    _assertApiSuccess(j);
    return j;
  }

  /// Link an older warehouse rack booking to its crop journey batch.
  static Future<Map<String,dynamic>> linkWarehouseBookingBatch({required int bookingId, required String batchId}) async {
    await WarehouseManagerService.ensureFreshToken();
    final r = await http.patch(
      Uri.parse('${WarehouseManagerService._base}/api/farmers/warehouse/bookings/$bookingId/batch/'),
      headers: WarehouseManagerService._authHdrs,
      body: jsonEncode({'batch_id': _canonicalBatchId(batchId)}),
    ).timeout(const Duration(seconds: 20));
    return WarehouseManagerService._parseResponse(r);
  }

  /// POST /api/farmers/farmer/rack-bookings/<id>/respond/ — farmer books or
  /// rejects a warehouse's quotation. Quotation API doc, Step 3.
  /// Throws with the server's message on 409 (booking not in `quoted` state).
  static Future<Map<String,dynamic>> respondToRackQuote({
    required int    bookingId,
    required bool   book,        // true = "book", false = "reject"
    String          reason = '',
  }) async {
    final body = <String,dynamic>{
      'decision': book ? 'book' : 'reject',
      if (!book && reason.isNotEmpty) 'reason': reason,
    };
    final r = await http.post(
      Uri.parse('$baseUrl/api/farmers/farmer/rack-bookings/$bookingId/respond/'),
      headers: _authHeaders, body: jsonEncode(body),
    ).timeout(const Duration(seconds: 20));
    return _parseNewMap(r);
  }

  /// POST /api/farmers/vehicle-bookings/<id>/respond/ — farmer books or
  /// rejects a warehouse/transport's vehicle quotation. Same shape as the
  /// rack version above. Quotation API doc, vehicle Step 3.
  static Future<Map<String,dynamic>> respondToVehicleQuote({
    required int    bookingId,
    required bool   book,
    String          reason = '',
  }) async {
    final body = <String,dynamic>{
      'decision': book ? 'book' : 'reject',
      if (!book && reason.isNotEmpty) 'reason': reason,
    };
    final r = await http.post(
      Uri.parse('$baseUrl/api/farmers/vehicle-bookings/$bookingId/respond/'),
      headers: _authHeaders, body: jsonEncode(body),
    ).timeout(const Duration(seconds: 20));
    return _parseNewMap(r);
  }

  /// DELETE /api/farmers/farmer/rack-bookings/<id>/  — soft cancel, API doc §5.1
  static Future<void> cancelRackBooking(int id) async {
    final r = await http.delete(
      Uri.parse('$baseUrl/api/farmers/farmer/rack-bookings/$id/'),
      headers: _authHeaders,
    ).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200 && r.statusCode != 204) {
      try {
        final j = jsonDecode(r.body);
        throw Exception(j['message']?.toString() ?? 'Cancel failed');
      } catch (_) { throw Exception('HTTP ${r.statusCode}'); }
    }
  }

  /// DELETE /api/farmers/vehicle-bookings/<id>/  — cancel pending vehicle booking
  static Future<void> cancelVehicleBooking(int id) async {
    final r = await http.delete(
      Uri.parse('$baseUrl/api/farmers/vehicle-bookings/$id/'),
      headers: _authHeaders,
    ).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200 && r.statusCode != 204) {
      try {
        final j = jsonDecode(r.body);
        throw Exception(j['message']?.toString() ?? 'Cancel failed');
      } catch (_) { throw Exception('HTTP ${r.statusCode}'); }
    }
  }

  // ── Internal helpers for new endpoints (named to avoid clash with existing _parseList) ──

  static List<Map<String,dynamic>> _parseNewList(http.Response r) {
    if (r.statusCode >= 400) throw Exception('HTTP ${r.statusCode}');
    final body = r.body.trim();
    if (body.isEmpty) return [];
    try {
      final j = jsonDecode(body);
      if (j is List) return j.map((e) => Map<String,dynamic>.from(e as Map)).toList();
      if (j is Map) {
        for (final k in ['data', 'results', 'warehouses', 'items', 'bookings']) {
          if (j[k] is List) {
            return (j[k] as List)
              .map((e) => Map<String,dynamic>.from(e as Map)).toList();
          }
        }
        final nested = j['data'];
        if (nested is Map) {
          for (final k in ['results', 'warehouses', 'items', 'bookings']) {
            if (nested[k] is List) {
              return (nested[k] as List)
                  .map((e) => Map<String,dynamic>.from(e as Map)).toList();
            }
          }
        }
      }
    } catch (_) {}
    return [];
  }

  static Map<String,dynamic> _parseNewMap(http.Response r) {
    if (r.statusCode >= 400) {
      String msg = '';
      try {
        final j = jsonDecode(r.body);
        if (j is Map) {
          msg = flattenServerMessage(j['message'] ?? j['detail'] ?? j['error'] ?? j['errors']);
        }
      } catch (_) {}
      if (msg.isNotEmpty) throw ServerMessageException(msg, r.statusCode);
      throw Exception('HTTP ${r.statusCode}');
    }
    final body = r.body.trim();
    if (body.isEmpty) return {'success': true};
    try {
      final j = jsonDecode(body);
      if (j is Map<String,dynamic>) {
        if (j['data'] is Map<String,dynamic>) {
          // Unwrap the envelope's `data` payload, but keep the envelope's
          // own success/message — otherwise a 200 OK with {success:true,
          // data:{...}} would come back with no 'success' key at all,
          // and callers checking res['success'] == true would always see
          // false even though the request genuinely succeeded.
          final data = Map<String,dynamic>.from(j['data'] as Map);
          data['success'] ??= j['success'] ?? true;
          if (j['message'] != null) data['message'] ??= j['message'];
          return data;
        }
        return j;
      }
    } catch (_) {}
    return {'success': true};
  }

  /// GET /api/farmers/notifications/ — farmer notifications about VEHICLE
  /// bookings (farmer token).
  static Future<List<Map<String, dynamic>>> getFarmerNotifications() async {
    if (accessToken == null) return [];
    final url = '$baseUrl/api/farmers/notifications/';
    var r = await http
        .get(Uri.parse(url), headers: _authHeaders)
        .timeout(const Duration(seconds: 20));
    if (r.statusCode == 401) {
      try {
        await refreshAccessToken();
        r = await http
            .get(Uri.parse(url), headers: _authHeaders)
            .timeout(const Duration(seconds: 20));
      } catch (_) {}
    }
    if (r.statusCode != 200) return [];
    final j = normalizeEnvelope(jsonDecode(r.body));
    if (j is Map && j['data'] is List) {
      return (j['data'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  /// PATCH /api/farmers/notifications/<id>/ {"is_read": true} — mark a
  /// vehicle-booking notification read.
  static Future<void> markNotificationRead(int id) async {
    try {
      await http.patch(
        Uri.parse('$baseUrl/api/farmers/notifications/$id/'),
        headers: {..._authHeaders, 'Content-Type': 'application/json'},
        body: jsonEncode({'is_read': true}),
      ).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// DELETE /api/farmers/notifications/<id>/ — remove a vehicle-booking notification.
  static Future<void> deleteNotification(int id) async {
    try {
      await http.delete(
        Uri.parse('$baseUrl/api/farmers/notifications/$id/'),
        headers: _authHeaders,
      ).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// GET /api/farmers/notifications/rack-bookings/ — farmer notifications
  /// about RACK/warehouse bookings. A separate feed from vehicle
  /// notifications above — the two must be fetched and merged separately.
  static Future<List<Map<String, dynamic>>> getFarmerRackNotifications() async {
    if (accessToken == null) return [];
    final url = '$baseUrl/api/farmers/notifications/rack-bookings/';
    var r = await http
        .get(Uri.parse(url), headers: _authHeaders)
        .timeout(const Duration(seconds: 20));
    if (r.statusCode == 401) {
      try {
        await refreshAccessToken();
        r = await http
            .get(Uri.parse(url), headers: _authHeaders)
            .timeout(const Duration(seconds: 20));
      } catch (_) {}
    }
    if (r.statusCode != 200) return [];
    final j = normalizeEnvelope(jsonDecode(r.body));
    if (j is Map && j['data'] is List) {
      return (j['data'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  /// PATCH /api/farmers/notifications/rack-bookings/<id>/ {"is_read": true}
  /// — mark a rack-booking notification read.
  static Future<void> markRackNotificationRead(int id) async {
    try {
      await http.patch(
        Uri.parse('$baseUrl/api/farmers/notifications/rack-bookings/$id/'),
        headers: {..._authHeaders, 'Content-Type': 'application/json'},
        body: jsonEncode({'is_read': true}),
      ).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// DELETE /api/farmers/notifications/rack-bookings/<id>/ — remove a
  /// rack-booking notification. (Not explicitly documented alongside the
  /// others, but mirrors the vehicle endpoint's DELETE — safe best-effort
  /// call; a 404 here is harmless since this is fire-and-forget.)
  static Future<void> deleteRackNotification(int id) async {
    try {
      await http.delete(
        Uri.parse('$baseUrl/api/farmers/notifications/rack-bookings/$id/'),
        headers: _authHeaders,
      ).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// Merged feed of both vehicle AND rack-booking notifications for the
  /// farmer. Each item is tagged with '_source': 'vehicle' or 'rack' so
  /// mark-read/delete calls know which endpoint to use — the two id
  /// spaces are independent.
  static Future<List<Map<String, dynamic>>> getAllFarmerNotifications() async {
    final results = await Future.wait([
      getFarmerNotifications().catchError((_) => <Map<String, dynamic>>[]),
      getFarmerRackNotifications().catchError((_) => <Map<String, dynamic>>[]),
    ]);
    final vehicle = results[0].map((n) => {...n, '_source': 'vehicle'}).toList();
    final rack    = results[1].map((n) => {...n, '_source': 'rack'}).toList();
    return [...vehicle, ...rack];
  }

  /// GET /api/farmers/invitations/?status=pending|accepted|declined
  /// Warehouse invitations this farmer has received.
  static Future<List<Map<String, dynamic>>> getReceivedInvitations({String? status}) async {
    if (accessToken == null) return [];
    final url = '$baseUrl/api/farmers/invitations/'
        '${status != null ? "?status=$status" : ""}';
    var r = await http.get(Uri.parse(url), headers: _authHeaders)
        .timeout(const Duration(seconds: 20));
    if (r.statusCode == 401) {
      try {
        await refreshAccessToken();
        r = await http.get(Uri.parse(url), headers: _authHeaders)
            .timeout(const Duration(seconds: 20));
      } catch (_) {}
    }
    if (r.statusCode != 200) return [];
    final j = normalizeEnvelope(jsonDecode(r.body));
    if (j is Map && j['data'] is List) {
      return (j['data'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  /// PATCH /api/farmers/invitations/<id>/  { "status": "accepted" | "declined" }
  static Future<Map<String, dynamic>> respondToInvitation({
    required int invitationId,
    required String status, // "accepted" | "declined"
  }) async {
    final url = '$baseUrl/api/farmers/invitations/$invitationId/';
    var r = await http.patch(Uri.parse(url),
        headers: {..._authHeaders, 'Content-Type': 'application/json'},
        body: jsonEncode({'status': status}))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode == 401) {
      try {
        await refreshAccessToken();
        r = await http.patch(Uri.parse(url),
            headers: {..._authHeaders, 'Content-Type': 'application/json'},
            body: jsonEncode({'status': status}))
            .timeout(const Duration(seconds: 20));
      } catch (_) {}
    }
    return jsonDecode(r.body) as Map<String, dynamic>;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  TRAVEL LOCATION SERVICE
//
//  POST /api/farmers/travel-locations/batch/
//  GET  /api/farmers/travel-locations/list/
//  GET  /api/farmers/travel-locations/by-day/
// ═══════════════════════════════════════════════════════════════════════════

class TravelLocationPoint {
  final double lat;
  final double lon;
  final DateTime recordedAt;
  final double? accuracy;

  const TravelLocationPoint({
    required this.lat,
    required this.lon,
    required this.recordedAt,
    this.accuracy,
  });

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{
      'lat':         lat,
      'lon':         lon,
      'recorded_at': recordedAt.toUtc().toIso8601String(),
    };
    if (accuracy != null) m['accuracy'] = accuracy;
    return m;
  }
}

class TravelLocationService {
  static String get _base => AppEnv.apiBaseUrl;
  static Map<String, String> get _authHdrs => {
    'Content-Type':  'application/json',
    'Accept':        'application/json',
    if (ApiService.accessToken != null)
      'Authorization': 'Bearer ${ApiService.accessToken}',
  };

  /// POST /api/farmers/travel-locations/batch/
  /// Uploads a list of GPS points recorded during a path walk.
  static Future<bool> postBatch(List<TravelLocationPoint> points) async {
    if (points.isEmpty) return true;
    try {
      final body = jsonEncode({
        'locations': points.map((p) => p.toJson()).toList(),
      });
      var r = await http.post(
        Uri.parse('$_base/api/farmers/travel-locations/batch/'),
        headers: _authHdrs,
        body: body,
      ).timeout(const Duration(seconds: 20));
      // Auto-refresh token once on 401
      if (r.statusCode == 401) {
        try { await ApiService.refreshAccessToken(); } catch (_) {}
        r = await http.post(
          Uri.parse('$_base/api/farmers/travel-locations/batch/'),
          headers: _authHdrs,
          body: body,
        ).timeout(const Duration(seconds: 20));
      }
      return r.statusCode == 200 || r.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  /// GET /api/farmers/travel-locations/list/
  /// Returns flat list of all recorded locations for the current farmer.
  /// Pass [farmerId] to filter by a specific farmer.
  static Future<List<Map<String, dynamic>>> getList({int? farmerId}) async {
    try {
      final uri = Uri.parse('$_base/api/farmers/travel-locations/list/'
          '${farmerId != null ? '?farmer_id=$farmerId' : ''}');
      var r = await http.get(uri, headers: _authHdrs)
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 401) {
        try { await ApiService.refreshAccessToken(); } catch (_) {}
        r = await http.get(uri, headers: _authHdrs)
            .timeout(const Duration(seconds: 15));
      }
      if (r.statusCode == 200) {
        final j = jsonDecode(r.body);
        if (j is List) return j.map((e) => Map<String,dynamic>.from(e as Map)).toList();
        if (j is Map && j['results'] is List) {
          return (j['results'] as List).map((e) => Map<String,dynamic>.from(e as Map)).toList();
        }
      }
    } catch (_) {}
    return [];
  }

  /// GET /api/farmers/travel-locations/by-day/
  /// Returns locations grouped by day with retention info.
  static Future<Map<String, dynamic>> getByDay() async {
    try {
      var r = await http.get(
        Uri.parse('$_base/api/farmers/travel-locations/by-day/'),
        headers: _authHdrs,
      ).timeout(const Duration(seconds: 15));
      if (r.statusCode == 401) {
        try { await ApiService.refreshAccessToken(); } catch (_) {}
        r = await http.get(
          Uri.parse('$_base/api/farmers/travel-locations/by-day/'),
          headers: _authHdrs,
        ).timeout(const Duration(seconds: 15));
      }
      if (r.statusCode == 200) {
        return jsonDecode(r.body) as Map<String, dynamic>;
      }
    } catch (_) {}
    return {};
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  MARKET HISTORY SERVICE
//
//  POST /api/farmers/market/save
//  {
//    "prices": [
//      { "crop": "tomato", "date": "2024-01-15",
//        "price": 25.50, "mandi": "Delhi" }
//    ],
//    "cleanup": true
//  }
//
//  GET /api/farmers/market/history?crop=tomato&days=7
//  → { "crop": "tomato", "days": 7,
//      "history": [{ "date": "...", "price": ..., "min_price": ...,
//                    "max_price": ..., "mandi": "..." }] }
// ═══════════════════════════════════════════════════════════════════════════

class MarketPriceEntry {
  final String crop;
  final String date;   // yyyy-MM-dd
  final double price;
  final String mandi;

  const MarketPriceEntry({
    required this.crop,
    required this.date,
    required this.price,
    required this.mandi,
  });

  Map<String, dynamic> toJson() => {
    'crop':  crop,
    'date':  date,
    'price': price,
    'mandi': mandi,
  };
}

class MarketHistoryEntry {
  final String date;       // yyyy-MM-dd
  final double price;      // modal / average price
  final double? minPrice;
  final double? maxPrice;
  final String? mandi;
  final String? unit;      // e.g. "₹/quintal"

  const MarketHistoryEntry({
    required this.date,
    required this.price,
    this.minPrice,
    this.maxPrice,
    this.mandi,
    this.unit,
  });

  factory MarketHistoryEntry.fromJson(Map<String, dynamic> j) =>
      MarketHistoryEntry(
        date:     j['date']      as String? ?? '',
        price:    (j['price']    as num?)?.toDouble() ?? 0.0,
        minPrice: (j['min_price'] as num?)?.toDouble(),
        maxPrice: (j['max_price'] as num?)?.toDouble(),
        mandi:    j['mandi']     as String?,
        unit:     j['unit']      as String?,
      );
}

class MarketHistoryResult {
  final String              crop;
  final int                 days;
  final List<MarketHistoryEntry> history;

  const MarketHistoryResult({
    required this.crop,
    required this.days,
    required this.history,
  });
}

class MarketHistoryService {
  static String get _base => AppEnv.apiBaseUrl;

  static String? _lastSaveSignature;
  static Future<bool>? _saveInflight;
  /// Payloads we already tried to save this session (stops failed-save loops).
  static final Set<String> _saveAttempted = {};

  static Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Accept':       'application/json',
    if (ApiService.accessToken != null)
      'Authorization': 'Bearer ${ApiService.accessToken}',
  };

  // ── POST /api/farmers/market/save ────────────────────────────────────
  /// Persists a batch of live mandi prices to the backend.
  /// [cleanup] = true asks the server to prune entries older than 30 days.
  static Future<bool> savePrices({
    required List<MarketPriceEntry> prices,
    bool cleanup = true,
  }) async {
    if (prices.isEmpty) return true;

    final signature = jsonEncode({
      'prices': prices.map((p) => p.toJson()).toList(),
      'cleanup': cleanup,
    });
    if (_lastSaveSignature == signature) return true;
    if (_saveAttempted.contains(signature)) return false;
    if (_saveInflight != null) return _saveInflight!;

    _saveAttempted.add(signature);

    _saveInflight = _savePricesUncached(
      prices: prices,
      cleanup: cleanup,
      body: signature,
    ).then((ok) {
      if (ok) _lastSaveSignature = signature;
      return ok;
    }).whenComplete(() => _saveInflight = null);

    return _saveInflight!;
  }

  static Future<bool> _savePricesUncached({
    required List<MarketPriceEntry> prices,
    required bool cleanup,
    required String body,
  }) async {
    try {
      final uri = Uri.parse('$_base/api/farmers/market/save');
      dev.log('► POST /api/farmers/market/save  (${prices.length} entries)');
      final r = await http
          .post(uri, headers: _headers, body: body)
          .timeout(const Duration(seconds: 20));
      dev.log('◄ ${r.statusCode} /api/farmers/market/save');

      if (r.statusCode == 401) {
        await ApiService.refreshAccessToken();
        final r2 = await http
            .post(uri, headers: _headers, body: body)
            .timeout(const Duration(seconds: 20));
        return r2.statusCode >= 200 && r2.statusCode < 300;
      }
      return r.statusCode >= 200 && r.statusCode < 300;
    } catch (e) {
      dev.log('MarketHistoryService.savePrices error: $e');
      return false;
    }
  }

  // ── GET /api/farmers/market/history?crop=tomato&days=7 ───────────────
  /// Fetches [days] days of price history for [crop].
  static Future<MarketHistoryResult> fetchHistory({
    required String crop,
    int days = 7,
  }) async {
    final c = crop.toLowerCase().trim();
    final key = 'market_history:$c:$days';
    return ApiResponseCache.getOrFetch(key, () async {
      try {
        final uri = Uri.parse('$_base/api/farmers/market/history')
            .replace(queryParameters: {'crop': c, 'days': days.toString()});
        dev.log('► GET /api/farmers/market/history?crop=$crop&days=$days');
        final r = await http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 20));
        dev.log('◄ ${r.statusCode} /api/farmers/market/history');

        if (r.statusCode == 401) {
          await ApiService.refreshAccessToken();
          final r2 = await http
              .get(uri, headers: _headers)
              .timeout(const Duration(seconds: 20));
          if (r2.statusCode != 200) {
            throw Exception('HTTP ${r2.statusCode}');
          }
          return _parse(crop, days, r2.body);
        }
        if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
        return _parse(crop, days, r.body);
      } catch (e) {
        dev.log('MarketHistoryService.fetchHistory error: $e');
        rethrow;
      }
    });
  }

  static MarketHistoryResult _parse(String crop, int days, String body) {
    final j = jsonDecode(body);
    // Accepts both a wrapped object { "history": [...] } and a bare list
    List<dynamic> raw;
    if (j is Map<String, dynamic>) {
      raw = (j['history'] ?? j['results'] ?? j['data'] ?? []) as List;
    } else if (j is List) {
      raw = j;
    } else {
      raw = [];
    }
    final entries = raw
        .whereType<Map<String, dynamic>>()
        .map(MarketHistoryEntry.fromJson)
        .where((e) => e.date.isNotEmpty && e.price > 0)
        .toList()
      // Sort ascending by date so the chart plots left→right chronologically
      ..sort((a, b) => a.date.compareTo(b.date));

    return MarketHistoryResult(crop: crop, days: days, history: entries);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  WAREHOUSE MANAGER SERVICE
// ═══════════════════════════════════════════════════════════════════════════
// ═══════════════════════════════════════════════════════════════════════════
//  WAREHOUSE MANAGER SERVICE  —  /api/farmers/warehouse/
// ═══════════════════════════════════════════════════════════════════════════
class WarehouseManagerService {
  static String get _base => AppEnv.apiBaseUrl;
  static String? _token; // own JWT separate from farmer token
  static String? _refreshTok; // login returns it; it used to be thrown away

  /// Keeps BOTH tokens from a login/register response. Only the access token
  /// was kept before, and it expires after 60 minutes (JWT_ACCESS_MINUTES);
  /// from then on every warehouse call — farmers list, booking inbox,
  /// sending a quotation, accept/reject — answered 401 until the owner
  /// logged in again.
  static Future<void> _captureTokens(Map<String, dynamic> j) async {
    // Login contract: tokens are returned under data.access and data.refresh.
    final d = j['data'];
    final payload = d is Map ? d : j;
    final a = payload['access'];
    if (a is String && a.isNotEmpty) _token = a;
    final r = payload['refresh'];
    if (r is String && r.isNotEmpty) _refreshTok = r;
    if (_token != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('warehouse_access_token', _token!);
      if (_refreshTok != null) {
        await prefs.setString('warehouse_refresh_token', _refreshTok!);
      }
    }
  }

  /// Restore the warehouse session independently of the farmer session.
  /// Call this before authenticated warehouse API requests after a page reload.
  static Future<bool> restoreWarehouseSession() async {
    if (_token != null && _token!.isNotEmpty) return true;
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString('warehouse_access_token');
    _refreshTok = prefs.getString('warehouse_refresh_token');
    return _token != null && _token!.isNotEmpty;
  }

  static Future<void> clearWarehouseSession() async {
    _token = null;
    _refreshTok = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('warehouse_access_token');
    await prefs.remove('warehouse_refresh_token');
  }

  static bool _tokenExpiresSoon() {
    final t = _token;
    if (t == null) return false;
    try {
      final parts = t.split('.');
      if (parts.length != 3) return false;
      final payload = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map;
      final exp = payload['exp'];
      if (exp is! num) return false;
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      return nowSec >= exp.toInt() - 60; // already expired, or within a minute
    } catch (_) {
      return false;
    }
  }

  /// Refreshes the warehouse access token when it has expired or is about to.
  /// Call at the top of any request that needs the warehouse token. Never
  /// throws: if refreshing isn't possible the request goes out as before and
  /// the server's 401 is reported normally.
  static Future<void> ensureFreshToken() async {
    await restoreWarehouseSession();
    if (_refreshTok == null || !_tokenExpiresSoon()) return;
    try {
      final r = await http.post(
        Uri.parse('$_base/api/farmers/token/refresh/'),
        headers: _hdrs, body: jsonEncode({'refresh': _refreshTok}),
      ).timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        final j = jsonDecode(r.body);
        if (j is Map) {
          if (j['access'] is String) _token = j['access'] as String;
          if (j['refresh'] is String) _refreshTok = j['refresh'] as String;
          final prefs = await SharedPreferences.getInstance();
          if (_token != null) await prefs.setString('warehouse_access_token', _token!);
          if (_refreshTok != null) await prefs.setString('warehouse_refresh_token', _refreshTok!);
        }
      }
    } catch (_) {}
  }
  /// Raw token (no "Bearer " prefix) — needed for the chat WebSocket's
  /// ?token= query param, unlike authHeaders which is for REST calls.
  static String? get token => _token;

  static Map<String, dynamic> _parseResponse(http.Response r) {
    final body = r.body.trim();
    if (body.isEmpty) {
      throw Exception('Empty response from server (HTTP ${r.statusCode})');
    }
    if (body.startsWith('<') || body.startsWith('<!')) {
      throw Exception(
        'Server error (HTTP ${r.statusCode}). Backend returned HTML instead of JSON.',
      );
    }
    try {
      final j = jsonDecode(body);
      if (j is! Map<String, dynamic>) {
        throw Exception('Unexpected response format (HTTP ${r.statusCode})');
      }
      if (r.statusCode >= 400) {
        final msg = flattenServerMessage(
            j['message'] ?? j['detail'] ?? j['error'] ?? j['errors']);
        throw ServerMessageException(
            msg.isNotEmpty ? msg : 'HTTP ${r.statusCode}', r.statusCode);
      }
      return normalizeEnvelope(j) as Map<String, dynamic>;
    } on FormatException {
      throw Exception(
        'Invalid server response (HTTP ${r.statusCode}). Expected JSON.',
      );
    }
  }

  static Map<String,String> get _hdrs => {
    'Content-Type': 'application/json',
    'Accept':       'application/json',
    if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io'))
      'ngrok-skip-browser-warning': 'true',
  };
  static Map<String,String> get _authHdrs => {
    'Content-Type':  'application/json',
    'Accept':        'application/json',
    if (_token != null && _token!.isNotEmpty) 'Authorization': 'Bearer $_token',
    if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io'))
      'ngrok-skip-browser-warning': 'true',
  };

  /// Public accessors used by widgets that need to make raw http calls
  /// (e.g. _VehicleBookingsSheetState fallback fetch).
  static String get baseUrl => _base;
  static Map<String,String> get authHeaders => _authHdrs;

  /// POST /api/farmers/upload/  (multipart/form-data, field "file")
  /// Uploads a PDF/JPG document and returns the parsed JSON which contains
  /// the `s3_key` to send with registration.
  static Future<Map<String,dynamic>> uploadDocument({
    required Uint8List bytes,
    required String fileName,
    String? contentType,   // e.g. "application/pdf" or "image/jpeg"
    String? folder,        // "Warehouse" | "Vehicles" | "Farmer" — omit only for license docs
    // Defaults to this warehouse manager's own token (_token). Farmer-side
    // callers (PhotoUploadService, purpose 'farmer_profile'/'farmer_farm')
    // pass ApiService.accessToken here instead, since a farmer uploading
    // their own photo should authenticate as themselves, not as whichever
    // warehouse manager (if any) happens to be logged in on this device.
    String? bearerTokenOverride,
  }) async {
    final uri = Uri.parse('$_base/api/farmers/upload/');
    final req = http.MultipartRequest('POST', uri)
      ..headers['Accept'] = 'application/json';
    if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io')) {
      req.headers['ngrok-skip-browser-warning'] = 'true';
    }
    final tokenToUse = bearerTokenOverride ?? _token;
    if (tokenToUse != null) {
      req.headers['Authorization'] = 'Bearer $tokenToUse';
    }
    if (folder != null && folder.isNotEmpty) {
      req.fields['folder'] = folder;
    }
    MediaType? mt;
    if (contentType != null && contentType.contains('/')) {
      final parts = contentType.split('/');
      mt = MediaType(parts[0], parts[1]);
    }
    req.files.add(http.MultipartFile.fromBytes(
      'file', bytes, filename: fileName, contentType: mt));
    final streamed = await req.send().timeout(const Duration(seconds: 60));
    final r = await http.Response.fromStream(streamed);
    return _parseResponse(r);
  }

  /// POST /api/farmers/warehouse/register/
  static Future<Map<String,dynamic>> register({
    required String username,
    required String warehouseName,
    required String phone,
    required String email,
    required String password,
    required String location,
    required String storageType,   // must be "normal" or "cold"
    required String licenseNumber,
    String licenseDocumentKey = '',           // s3_key from uploadDocument()
    String warehouseProfilePicture = '',      // s3_key, e.g. "Warehouse/12/profile.jpg"
    String warehousePicture = '',             // s3_key, e.g. "Warehouse/12/building.jpg"
    List<Map<String,String>> vehicles = const [],
    String gstNumber = '',
    double capacityTons = 0,
  }) async {
    final r = await http.post(
      Uri.parse('$_base/api/farmers/warehouse/register/'),
      headers: _hdrs,
      body: jsonEncode({
        'username':                     username,
        'password':                     password,
        'warehouse_name':               warehouseName,
        'capacity':                     capacityTons.toStringAsFixed(2),
        'storage_type':                 storageType,   // "normal" | "cold"
        'location':                     location,
        'phone':                        phone,
        'email':                        email,
        'gst_number':                   gstNumber,
        'license_number':               licenseNumber,
        'warehouse_license_document':   licenseDocumentKey,
        if (warehouseProfilePicture.isNotEmpty) 'warehouse_profile_picture': warehouseProfilePicture,
        if (warehousePicture.isNotEmpty)        'warehouse_picture':         warehousePicture,
        'has_transport_information':   vehicles.isNotEmpty,
        'vehicles':                     vehicles,
      }),
    ).timeout(const Duration(seconds: 20));
    final j = _parseResponse(r);
    // Cache access token on success
    await _captureTokens(j);
    return j;
  }

  /// PATCH /api/farmers/warehouse/license-view/ (warehouse token)
  /// Updates an already-registered warehouse's cover/profile photo (and,
  /// per the endpoint's name, presumably other license-related fields —
  /// only the photo fields are confirmed by the API spec, so that's all
  /// this sends).
  static Future<Map<String,dynamic>> updateWarehousePhotos({
    String? warehouseProfilePicture,
    String? warehousePicture,
  }) async {
    final r = await http.patch(
      Uri.parse('$_base/api/farmers/warehouse/license-view/'),
      headers: {..._authHdrs, 'Content-Type': 'application/json'},
      body: jsonEncode({
        if (warehouseProfilePicture != null && warehouseProfilePicture.isNotEmpty)
          'warehouse_profile_picture': warehouseProfilePicture,
        if (warehousePicture != null && warehousePicture.isNotEmpty)
          'warehouse_picture': warehousePicture,
      }),
    ).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  /// POST /api/farmers/warehouse/invitations/
  /// Warehouse invites a specific farmer to a specific rack.
  static Future<Map<String,dynamic>> sendInvitation({
    required int farmerId,
    required int rackId,
    required String message,
  }) async {
    final r = await http.post(
      Uri.parse('$_base/api/farmers/warehouse/invitations/'),
      headers: {..._authHdrs, 'Content-Type': 'application/json'},
      body: jsonEncode({
        'farmer_id': farmerId,
        'rack_id':   rackId,
        'message':   message,
      }),
    ).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  /// GET /api/farmers/warehouse/invitations/?status=pending|accepted|declined
  /// Warehouse's own sent invitations, so it can see status and avoid
  /// re-inviting a farmer it's already reached out to.
  static Future<List<Map<String,dynamic>>> getSentInvitations({String? status}) async {
    await ensureFreshToken();
    final uri = Uri.parse('$_base/api/farmers/warehouse/invitations/'
        '${status != null ? "?status=$status" : ""}');
    final r = await http.get(uri, headers: _authHdrs).timeout(const Duration(seconds: 20));
    final j = _parseResponse(r);
    final data = j['data'];
    if (data is List) return data.map((e) => Map<String,dynamic>.from(e as Map)).toList();
    return [];
  }

  static Future<Map<String,dynamic>> login({
    required String phoneNumber,
    required String password,
  }) async {
    final r = await http.post(
      Uri.parse('$_base/api/farmers/warehouse/login/'),
      headers: _hdrs,
      body: jsonEncode({'phone_number': phoneNumber, 'password': password}),
    ).timeout(const Duration(seconds: 20));
    final j = _parseResponse(r);
    await _captureTokens(j);
    return j;
  }

  /// GET /api/farmers/warehouse/inventory/
  static Future<List<Map<String,dynamic>>> getFarmerInventory() async {
    final r = await http.get(
        Uri.parse('$_base/api/farmers/warehouse/inventory/'),
        headers: _authHdrs)
        .timeout(const Duration(seconds: 20));
    final j = normalizeEnvelope(jsonDecode(r.body));
    if (j is Map && j['data'] is List) return (j['data'] as List).cast();
    if (j is List) return j.cast();
    return [];
  }

  /// GET /api/farmers/warehouse/transport-info/
  /// Returns the `data` object: { has_transport_information, transport_info: {...} }
  static Future<Map<String,dynamic>> getTransportInfo() async {
    final r = await http.get(
        Uri.parse('$_base/api/farmers/warehouse/transport-info/'),
        headers: _authHdrs)
        .timeout(const Duration(seconds: 20));
    final j = _parseResponse(r);
    final data = j['data'];
    return data is Map<String,dynamic> ? data : <String,dynamic>{};
  }

  /// POST /api/farmers/warehouse/racks/
  static Future<Map<String,dynamic>> createRack({
    required String rackCode,
    required String capacityTons,
    String status = 'empty',
    String notes = '',
  }) async {
    final r = await http.post(
      Uri.parse('$_base/api/farmers/warehouse/racks/'),
      headers: _authHdrs,
      body: jsonEncode({
        'rack_code':     rackCode,
        'capacity_tons': capacityTons,
        'status':        status,
        'notes':         notes,
      }),
    ).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  /// PATCH /api/farmers/warehouse/racks/<id>/
  /// Body: { "status": "filled", "notes": "Stored wheat" }
  static Future<Map<String, dynamic>> updateRack({
    required int rackId,
    required String status,
    String notes = '',
  }) async {
    final r = await http.patch(
      Uri.parse('$_base/api/farmers/warehouse/racks/$rackId/'),
      headers: _authHdrs,
      body: jsonEncode({
        'status': status,
        'notes':  notes,
      }),
    ).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  /// GET /api/farmers/warehouse/racks/
  static Future<List<Map<String, dynamic>>> getRacks() async {
    await ensureFreshToken();
    final r = await http.get(
      Uri.parse('$_base/api/farmers/warehouse/racks/'),
      headers: _authHdrs,
    ).timeout(const Duration(seconds: 20));
    final j = _parseResponse(r);
    final data = j['data'];
    if (data is List) {
      return data
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    return [];
  }

  /// GET /api/farmers/warehouse/bookings/
  static Future<List<Map<String, dynamic>>> getBookings() async {
    await ensureFreshToken();
    final r = await http.get(
      Uri.parse('$_base/api/farmers/warehouse/bookings/'),
      headers: _authHdrs,
    ).timeout(const Duration(seconds: 20));
    final j = _parseResponse(r);
    final data = j['data'] ?? j['results'];
    if (data is List) {
      final rows = data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      await Future.wait(rows.map((row) => ApiService._repairBookingBatch(row, warehouse: true)));
      return rows;
    }
    return [];
  }

  /// POST /api/farmers/warehouse/bookings/<id>/decision/
  static Future<Map<String, dynamic>> bookingDecision({
    required int bookingId,
    required String action,
    String ownerNote = '',
  }) async {
    final r = await http.post(
      Uri.parse('$_base/api/farmers/warehouse/bookings/$bookingId/decision/'),
      headers: _authHdrs,
      body: jsonEncode({
        'action':     action,
        'owner_note': ownerNote,
      }),
    ).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  VEHICLE / TRANSPORT FLOW (warehouse side)
  // ═══════════════════════════════════════════════════════════════════════

  /// PATCH /api/farmers/warehouse/transport-info/
  /// Updates the warehouse's transport profile + vehicle list.
  static Future<Map<String,dynamic>> updateTransportInfo({
    required String name,
    required String location,
    String gstNumber = '',
    String licenseDocument = '',
    required List<Map<String,String>> vehicles,
  }) async {
    final r = await http.patch(
      Uri.parse('$_base/api/farmers/warehouse/transport-info/'),
      headers: _authHdrs,
      body: jsonEncode({
        'name':             name,
        'location':         location,
        'gst_number':       gstNumber,
        'license_document': licenseDocument,
        'vehicles':         vehicles,
      }),
    ).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  /// POST /api/farmers/vehicle-availability/
  /// Per the API doc §3.2, POST creates or updates (no /<id>/ path needed).
  /// Fallback: if POST fails, try PUT then PATCH to the same base URL.
  static Future<Map<String,dynamic>> setVehicleAvailability({
    required String vehicleNumber,
    required String availableDate,
    required String availableFrom,
    required String availableTo,
    String status = 'active',
    String notes = '',
  }) async {
    final payload = {
      'status':         status,
      'available_date': availableDate,
      'available_from': availableFrom,
      'available_to':   availableTo,
      'vehicle_number': vehicleNumber,
      'notes':          notes,
    };
    final baseUrl = Uri.parse('$_base/api/farmers/vehicle-availability/');

    // ── Step 1: Try POST (creates or updates per API doc) ─────────────────
    try {
      final r = await http.post(baseUrl, headers: _authHdrs,
          body: jsonEncode(payload)).timeout(const Duration(seconds: 20));
      if (r.statusCode < 400) return _parseResponse(r);

      // ── Step 2: POST failed — try PUT to same URL ──────────────────────
      final rPut = await http.put(baseUrl, headers: _authHdrs,
          body: jsonEncode(payload)).timeout(const Duration(seconds: 20));
      if (rPut.statusCode < 400) return _parseResponse(rPut);

      // ── Step 3: Try PATCH to same URL ─────────────────────────────────
      final rPatch = await http.patch(baseUrl, headers: _authHdrs,
          body: jsonEncode(payload)).timeout(const Duration(seconds: 20));
      if (rPatch.statusCode < 400) return _parseResponse(rPatch);

      // ── Step 4: Try finding existing availability_id and PATCH /<id>/ ──
      try {
        final checkRes = await http.get(
          Uri.parse('$_base/api/farmers/warehouse-vehicles/'),
          headers: _authHdrs,
        ).timeout(const Duration(seconds: 15));
        if (checkRes.statusCode < 400 && checkRes.body.trim().isNotEmpty) {
          final j = jsonDecode(checkRes.body);
          List? list;
          if (j is List) { list = j; }
          else if (j is Map) {
            for (final k in ['data', 'results']) {
              if (j[k] is List) { list = j[k] as List; break; }
            }
          }
          if (list != null) {
            for (final item in list) {
              if (item is Map && item['vehicle_number']?.toString() == vehicleNumber) {
                final aid = item['availability_id'];
                if (aid != null) {
                  final id = (aid is num) ? aid.toInt() : int.tryParse(aid.toString());
                  if (id != null) {
                    final r2 = await http.patch(
                      Uri.parse('$_base/api/farmers/vehicle-availability/$id/'),
                      headers: _authHdrs, body: jsonEncode(payload),
                    ).timeout(const Duration(seconds: 20));
                    if (r2.statusCode < 400) return _parseResponse(r2);
                  }
                }
                break;
              }
            }
          }
        }
      } catch (_) {}

      // Return original POST response error
      return _parseResponse(r);
    } catch (e) {
      rethrow;
    }
  }

  /// GET /api/farmers/vehicle-bookings/received/
  /// Returns booking requests for THIS warehouse's vehicles (provider view).
  /// Tries /received/ first (correct endpoint), then ?role=provider,
  /// then the plain endpoint as final fallback.
  static Future<List<Map<String,dynamic>>> getVehicleBookings() async {
    await ensureFreshToken();
    List<Map<String,dynamic>> parseList(dynamic j) {
      if (j is List) {
        return j.map((e) => Map<String,dynamic>.from(e as Map)).toList();
      } else if (j is Map<String,dynamic>) {
        for (final key in ['data', 'results', 'bookings']) {
          if (j[key] is List) {
            return (j[key] as List).map((e) => Map<String,dynamic>.from(e as Map)).toList();
          }
        }
      }
      return [];
    }

    // Try 1: dedicated /received/ endpoint — filters by authenticated provider
    try {
      final r = await http.get(
        Uri.parse('$_base/api/farmers/vehicle-bookings/received/'),
        headers: _authHdrs,
      ).timeout(const Duration(seconds: 15));
      final body = r.body.trim();
      if (body.isNotEmpty && r.statusCode < 400) {
        final list = parseList(jsonDecode(body));
        if (list.isNotEmpty) return list;
      }
    } catch (_) {}

    // Try 2: ?role=provider query param
    try {
      final r = await http.get(
        Uri.parse('$_base/api/farmers/vehicle-bookings/?role=provider'),
        headers: _authHdrs,
      ).timeout(const Duration(seconds: 15));
      final body = r.body.trim();
      if (body.isNotEmpty && r.statusCode < 400) {
        final list = parseList(jsonDecode(body));
        if (list.isNotEmpty) return list;
      }
    } catch (_) {}

    // Try 3: plain endpoint (returns all visible to this token)
    try {
      final r = await http.get(
        Uri.parse('$_base/api/farmers/vehicle-bookings/'),
        headers: _authHdrs,
      ).timeout(const Duration(seconds: 15));
      final body = r.body.trim();
      if (body.isNotEmpty && r.statusCode < 400) {
        final list = parseList(jsonDecode(body));
        if (list.isNotEmpty) return list;
      }
    } catch (_) {}

    return [];
  }

  /// GET /api/farmers/vehicle-bookings/  (no filter — all bookings visible to this token)
  /// Used as a fallback in the notification-based booking display to resolve
  /// real booking IDs for the /decision/ endpoint.
  static Future<List<Map<String,dynamic>>> getRawVehicleBookings() async {
    await ensureFreshToken();
    try {
      final r = await http.get(
        Uri.parse('$_base/api/farmers/vehicle-bookings/'),
        headers: _authHdrs,
      ).timeout(const Duration(seconds: 15));
      if (r.statusCode < 400 && r.body.trim().isNotEmpty) {
        final j = jsonDecode(r.body);
        if (j is List) return j.map((e) => Map<String,dynamic>.from(e as Map)).toList();
        if (j is Map) {
          for (final key in ['data', 'results', 'bookings']) {
            if (j[key] is List) {
              return (j[key] as List).map((e) => Map<String,dynamic>.from(e as Map)).toList();
            }
          }
        }
      }
    } catch (_) {}
    return [];
  }

  /// PATCH /api/farmers/vehicle-bookings/<id>/decision/
  /// status: "accepted" | "rejected"
  static Future<Map<String,dynamic>> decideVehicleBooking({
    required int bookingId,
    required String status,
    String providerNote = '',
  }) async {
    await ensureFreshToken();
    final r = await http.patch(
      Uri.parse('$_base/api/farmers/vehicle-bookings/$bookingId/decision/'),
      headers: _authHdrs,
      body: jsonEncode({
        'status':        status,
        'provider_note': providerNote,
      }),
    ).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  /// GET /api/farmers/notifications/  (uses warehouse token) — VEHICLE
  /// booking notifications only.
  static Future<List<Map<String,dynamic>>> getVehicleNotifications() async {
    await ensureFreshToken();
    final r = await http.get(
      Uri.parse('$_base/api/farmers/notifications/'),
      headers: _authHdrs,
    ).timeout(const Duration(seconds: 20));
    final j = _parseResponse(r);
    final data = j['data'];
    return data is List
        ? data.map((e) => Map<String,dynamic>.from(e as Map)).toList()
        : <Map<String,dynamic>>[];
  }

  /// GET /api/farmers/notifications/rack-bookings/  (uses warehouse token)
  /// — RACK/warehouse booking notifications. A separate feed from vehicle
  /// notifications — must be fetched independently.
  static Future<List<Map<String,dynamic>>> getRackNotifications() async {
    await ensureFreshToken();
    final r = await http.get(
      Uri.parse('$_base/api/farmers/notifications/rack-bookings/'),
      headers: _authHdrs,
    ).timeout(const Duration(seconds: 20));
    final j = _parseResponse(r);
    final data = j['data'];
    return data is List
        ? data.map((e) => Map<String,dynamic>.from(e as Map)).toList()
        : <Map<String,dynamic>>[];
  }

  /// Merged feed of both vehicle AND rack-booking notifications — this is
  /// what the bell badge should use. The old getNotifications() only ever
  /// checked the vehicle endpoint, which is why rack/warehouse booking
  /// requests, quotes, accepts, rejects, and cancellations never showed up
  /// for a warehouse manager at all.
  static Future<List<Map<String,dynamic>>> getNotifications() async {
    await ensureFreshToken();
    final results = await Future.wait([
      getVehicleNotifications().catchError((_) => <Map<String,dynamic>>[]),
      getRackNotifications().catchError((_) => <Map<String,dynamic>>[]),
    ]);
    final vehicle = results[0].map((n) => {...n, '_source': 'vehicle'}).toList();
    final rack    = results[1].map((n) => {...n, '_source': 'rack'}).toList();
    return [...vehicle, ...rack];
  }

  /// PATCH /api/farmers/notifications/<id>/ {"is_read": true} — mark a
  /// vehicle-booking notification read (warehouse token).
  static Future<void> markVehicleNotificationRead(int id) async {
    try {
      await http.patch(
        Uri.parse('$_base/api/farmers/notifications/$id/'),
        headers: {..._authHdrs, 'Content-Type': 'application/json'},
        body: jsonEncode({'is_read': true}),
      ).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// PATCH /api/farmers/notifications/rack-bookings/<id>/ {"is_read": true}
  /// — mark a rack-booking notification read (warehouse token).
  static Future<void> markRackNotificationRead(int id) async {
    try {
      await http.patch(
        Uri.parse('$_base/api/farmers/notifications/rack-bookings/$id/'),
        headers: {..._authHdrs, 'Content-Type': 'application/json'},
        body: jsonEncode({'is_read': true}),
      ).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// GET /api/farmers/summary/ — full dashboard summary data
  /// Handles: plain list, {data:[...]}, {data:{...}}, or flat object
  static Future<Map<String,dynamic>> getDashboardSummary() async {
    final attempts = [_authHdrs, const {'Accept': 'application/json', 'Content-Type': 'application/json'}];
    for (final hdrs in attempts) {
      try {
        final r = await http.get(
            Uri.parse('$_base/api/farmers/summary/'),
            headers: hdrs)
            .timeout(const Duration(seconds: 20));
        if (r.statusCode != 200) continue;
        final j = jsonDecode(r.body);

        // Case 1: API returns a plain list of farmers
        if (j is List) {
          return {
            'farmers':          j.cast<Map<String,dynamic>>(),
            'total_farmers':    j.length,
            'active_farmers':   j.where((f) => (f as Map)['status'] == 'Active').length,
          };
        }

        if (j is Map<String,dynamic>) {
          // Case 2: {success, data: [...]}
          if (j['data'] is List) {
            final list = (j['data'] as List).cast<Map<String,dynamic>>();
            return {
              ...j,
              'farmers':        list,
              'total_farmers':  j['total_farmers'] ?? list.length,
              'active_farmers': j['active_farmers'] ?? list.where((f) => f['status'] == 'Active').length,
            };
          }
          // Case 3: {success, data: {farmers:[...], ...}}
          if (j['data'] is Map<String,dynamic>) {
            final inner = j['data'] as Map<String,dynamic>;
            final list  = (inner['farmers'] as List?)?.cast<Map<String,dynamic>>() ?? [];
            return {...inner, 'farmers': list};
          }
          // Case 4: flat object with farmers key or flat summary
          return j;
        }
      } catch (_) { continue; }
    }
    return {};
  }


  // ── NEW ENDPOINTS (deployed 06/07/26) ─────────────────────

  /// GET /api/farmers/warehouse/pricing/
  static Future<Map<String,dynamic>> getPricing() async {
    final r = await http.get(Uri.parse('$_base/api/farmers/warehouse/pricing/'), headers: _authHdrs).timeout(const Duration(seconds: 15));
    if (r.statusCode >= 400) throw Exception('HTTP ${r.statusCode}');
    final j = jsonDecode(r.body.trim());
    if (j is Map && j['data'] is Map) return Map<String,dynamic>.from(j['data'] as Map);
    return j is Map<String,dynamic> ? j : {};
  }

  /// PUT /api/farmers/warehouse/pricing/
  static Future<Map<String,dynamic>> savePricing(Map<String,dynamic> payload) async {
    final r = await http.put(Uri.parse('$_base/api/farmers/warehouse/pricing/'), headers: _authHdrs, body: jsonEncode(payload)).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  /// GET /api/farmers/warehouse/all-bookings/
  static Future<List<Map<String,dynamic>>> getAllBookings() async {
    await ensureFreshToken();
    final r = await http.get(Uri.parse('$_base/api/farmers/warehouse/all-bookings/'), headers: _authHdrs).timeout(const Duration(seconds: 15));
    if (r.statusCode >= 400) throw Exception('HTTP ${r.statusCode}');
    final body = r.body.trim(); if (body.isEmpty) return [];
    final j = jsonDecode(body); List<dynamic>? list;
    if (j is List) { list = j; } else if (j is Map) { for (final k in ['data','results']) { if (j[k] is List) { list = j[k] as List; break; } } }
    return (list ?? []).map((e) => Map<String,dynamic>.from(e as Map)).toList();
  }

  /// GET /api/farmers/warehouse/farmers/
  static Future<List<Map<String,dynamic>>> getWarehouseFarmers() async {
    await ensureFreshToken();
    final r = await http.get(Uri.parse('$_base/api/farmers/warehouse/farmers/'), headers: _authHdrs).timeout(const Duration(seconds: 15));
    if (r.statusCode >= 400) throw Exception('HTTP ${r.statusCode}');
    final body = r.body.trim(); if (body.isEmpty) return [];
    final j = jsonDecode(body); List<dynamic>? list;
    if (j is List) { list = j; } else if (j is Map) { for (final k in ['data','results']) { if (j[k] is List) { list = j[k] as List; break; } } }
    return (list ?? []).map((e) => Map<String,dynamic>.from(e as Map)).toList();
  }

  /// GET /api/farmers/warehouse/all-farmers/ — warehouse-authorized
  /// directory of all growers. Keep pagination and tolerate the documented
  /// `data` envelope plus DRF's `results` envelope.
  static Future<List<Map<String, dynamic>>> getFarmerDirectory() async {
    await ensureFreshToken();
    final out = <Map<String, dynamic>>[];
    try {
      var url = '$_base/api/farmers/warehouse/all-farmers/?page_size=100';
      for (var page = 0; page < 100 && url.isNotEmpty; page++) {
        final r = await http.get(Uri.parse(url), headers: _authHdrs)
            .timeout(const Duration(seconds: 60));
        if (r.statusCode != 200) {
          dev.log('warehouse/all-farmers -> HTTP ${r.statusCode}: ${r.body}');
          throw Exception('Could not load farmer directory (HTTP ${r.statusCode}).');
        }
        final decoded = jsonDecode(r.body.trim());
        final j = normalizeEnvelope(decoded);
        List? items;
        if (j is List) {
          items = j;
        } else if (j is Map && j['data'] is List) {
          items = j['data'] as List;
        } else if (j is Map && j['results'] is List) {
          items = j['results'] as List;
        }
        if (items == null) {
          throw Exception('Farmer directory returned an unexpected response format.');
        }
        out.addAll(items.whereType<Map>().map((e) => Map<String, dynamic>.from(e)));
        final next = j is Map ? j['next'] : null;
        if (next is String && next.isNotEmpty) {
          // Django may return an absolute `next` URL using its internal host
          // (for example localhost:8005 behind a proxy). Keep pagination on
          // the configured API host so authenticated requests never switch
          // from the current local/ngrok backend to another origin.
          final resolved = Uri.parse(url).resolveUri(Uri.parse(next));
          final apiBase = Uri.parse(_base);
          url = apiBase.replace(
            path: resolved.path,
            query: resolved.hasQuery ? resolved.query : null,
            fragment: null,
          ).toString();
        } else {
          url = '';
        }
      }
    } catch (err) {
      dev.log('warehouse/all-farmers failed: $err');
      rethrow;
    }
    return out;
  }

  /// POST /api/farmers/warehouse/bookings/<id>/decision/ (enhanced with confirmed_price)
  static Future<Map<String,dynamic>> decideRackBookingEnhanced({required int bookingId, required String action, String ownerNote = '', double? confirmedPrice}) async {
    await ensureFreshToken();
    final body = <String,dynamic>{'action': action, 'owner_note': ownerNote, if (confirmedPrice != null && action == 'accept') 'confirmed_price': confirmedPrice};
    final r = await http.post(Uri.parse('$_base/api/farmers/warehouse/bookings/$bookingId/decision/'), headers: _authHdrs, body: jsonEncode(body)).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  /// POST /api/farmers/warehouse/bookings/<id>/quote/ — send a price quote
  /// without deciding yet. Quotation API doc, rack Step 2. Only valid while
  /// the booking is `pending`; server returns 409 otherwise.
  static Future<Map<String,dynamic>> sendRackQuote({
    required int    bookingId,
    required double originalPrice,
    double?         discountedPrice,
    String          priceNote = '',
  }) async {
    await ensureFreshToken();
    final body = <String,dynamic>{
      'original_price': originalPrice,
      if (discountedPrice != null) 'discounted_price': discountedPrice,
      if (priceNote.isNotEmpty) 'price_note': priceNote,
    };
    final r = await http.post(
      Uri.parse('$_base/api/farmers/warehouse/bookings/$bookingId/quote/'),
      headers: _authHdrs, body: jsonEncode(body),
    ).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  /// POST /api/farmers/vehicle-bookings/<id>/quote/ — same as above, for a
  /// vehicle booking. Quotation API doc, vehicle Step 2.
  static Future<Map<String,dynamic>> sendVehicleQuote({
    required int    bookingId,
    required double originalPrice,
    double?         discountedPrice,
    String          priceNote = '',
  }) async {
    await ensureFreshToken();
    final body = <String,dynamic>{
      'original_price': originalPrice,
      if (discountedPrice != null) 'discounted_price': discountedPrice,
      if (priceNote.isNotEmpty) 'price_note': priceNote,
    };
    final r = await http.post(
      Uri.parse('$_base/api/farmers/vehicle-bookings/$bookingId/quote/'),
      headers: _authHdrs, body: jsonEncode(body),
    ).timeout(const Duration(seconds: 20));
    return _parseResponse(r);
  }

  static Future<void> logout() async {
    final access = _token;
    final refresh = _refreshTok;
    await clearWarehouseSession();
    try {
      if (refresh != null && access != null) {
        await http.post(
          Uri.parse('$_base/api/farmers/logout/'),
          headers: {..._hdrs, 'Authorization': 'Bearer $access'},
          body: jsonEncode({'refresh': refresh}),
        ).timeout(const Duration(seconds: 10));
      }
    } catch (_) {
      // Local session is already cleared if the backend is offline.
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  WHOLESALER SERVICE  —  /api/farmers/wholesaler/
// ═══════════════════════════════════════════════════════════════════════════
class WholesalerService {
  static String get _base => AppEnv.apiBaseUrl;
  static String? _token;
  static String? _refreshToken;
  static String? get token => _token;

  static Map<String,String> get _hdrs => {
    'Content-Type': 'application/json', 'Accept': 'application/json',
    if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io')) 'ngrok-skip-browser-warning': 'true',
  };
  static Map<String,String> get _authHdrs => {
    ..._hdrs,
    if (_token != null && _token!.isNotEmpty) 'Authorization': 'Bearer $_token',
  };

  static Future<void> _saveTokens(dynamic payload) async {
    if (payload is! Map) return;
    final access = payload['access'];
    final refresh = payload['refresh'];
    if (access is String && access.isNotEmpty) _token = access;
    if (refresh is String && refresh.isNotEmpty) _refreshToken = refresh;
    if (_token != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('wholesaler_access_token', _token!);
      if (_refreshToken != null) await prefs.setString('wholesaler_refresh_token', _refreshToken!);
    }
  }

  static Future<bool> restoreSession() async {
    if (_token != null && _token!.isNotEmpty) return true;
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString('wholesaler_access_token');
    _refreshToken = prefs.getString('wholesaler_refresh_token');
    return _token != null && _token!.isNotEmpty;
  }

  static Future<void> logout() async {
    _token = null; _refreshToken = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('wholesaler_access_token');
    await prefs.remove('wholesaler_refresh_token');
  }

  static bool _expiresSoon() {
    try {
      final parts = _token!.split('.');
      if (parts.length != 3) return false;
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final exp = payload is Map ? payload['exp'] : null;
      return exp is num && DateTime.now().millisecondsSinceEpoch ~/ 1000 >= exp.toInt() - 60;
    } catch (_) { return false; }
  }

  static Future<void> ensureFreshToken() async {
    await restoreSession();
    if (_refreshToken == null || !_expiresSoon()) return;
    try {
      final r = await http.post(Uri.parse('$_base/api/farmers/token/refresh/'), headers: _hdrs,
        body: jsonEncode({'refresh': _refreshToken})).timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        final j = jsonDecode(r.body);
        if (j is Map) {
          if (j['access'] is String) _token = j['access'];
          if (j['refresh'] is String) _refreshToken = j['refresh'];
          final prefs = await SharedPreferences.getInstance();
          if (_token != null) await prefs.setString('wholesaler_access_token', _token!);
          if (_refreshToken != null) await prefs.setString('wholesaler_refresh_token', _refreshToken!);
        }
      }
    } catch (_) {}
  }

  static dynamic _decode(http.Response r, String fallback) {
    dynamic j;
    try { j = jsonDecode(r.body); } catch (_) { j = null; }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      final msg = j is Map ? (j['detail'] ?? j['error'] ?? j['message'])?.toString() : null;
      throw Exception(msg?.isNotEmpty == true ? msg : '$fallback (HTTP ${r.statusCode})');
    }
    return j;
  }

  static List<Map<String,dynamic>> _list(dynamic decoded, String key, String fallback) {
    dynamic rows = decoded;
    for (var i = 0; i < 4 && rows is Map; i++) {
      rows = rows['data'] ?? rows['results'] ?? rows[key] ?? rows['items'];
    }
    if (rows is! List) throw Exception('$fallback: unexpected response format.');
    return rows.whereType<Map>().map((e) => Map<String,dynamic>.from(e)).toList();
  }

  static Future<List<Map<String,dynamic>>> getCropTypes() async {
    final r = await http.get(Uri.parse('$_base/api/farmers/crop-types/'), headers: _hdrs).timeout(const Duration(seconds: 15));
    final j = _decode(r, 'Could not load crop types');
    // Backend contract: this endpoint returns a raw array [{id, name}].
    final rows = j is List ? j : _list(j, 'crop_types', 'Could not load crop types');
    return rows.whereType<Map>().map((e) {
      final m = Map<String,dynamic>.from(e); final raw = m['id'] ?? m['crop_type_id'];
      final id = raw is num ? raw.toInt() : int.tryParse('$raw');
      final name = (m['name'] ?? m['crop_name'] ?? '').toString().trim();
      return <String,dynamic>{...m, if (id != null) 'id': id, 'name': name};
    }).where((e) => e['id'] is int && (e['name'] as String).isNotEmpty).toList();
  }

  static Future<Map<String,dynamic>> register({required String username, required String fullName,
    required String businessName, required String phone, required String email, required String password,
    required String city, required String licenseNumber, required List<int> cropInterestIds, String gstNumber = ''}) async {
    final r = await http.post(Uri.parse('$_base/api/farmers/wholesaler/register/'), headers: _hdrs,
      body: jsonEncode({'username':username,'password':password,'full_name':fullName,'business_name':businessName,
        'city':city,'phone':phone,'email':email,'license_number':licenseNumber,'gst_number':gstNumber,'crop_interests':cropInterestIds}))
      .timeout(const Duration(seconds: 20));
    final j = _decode(r, 'Wholesaler registration failed');
    if (j is Map) { final d = j['data'] is Map ? j['data'] : j; await _saveTokens(d); return Map<String,dynamic>.from(j); }
    throw Exception('Registration returned an unexpected response.');
  }

  static Future<Map<String,dynamic>> login({required String username, required String password}) async {
    final r = await http.post(Uri.parse('$_base/api/farmers/wholesaler/login/'), headers: _hdrs,
      body: jsonEncode({'username':username,'password':password})).timeout(const Duration(seconds: 20));
    final j = _decode(r, 'Wholesaler login failed');
    if (j is Map) { final d = j['data'] is Map ? j['data'] : j; await _saveTokens(d); return Map<String,dynamic>.from(j); }
    throw Exception('Login returned an unexpected response.');
  }

  static Future<List<Map<String,dynamic>>> _getList(String path, String key, String label) async {
    await ensureFreshToken();
    final r = await http.get(Uri.parse('$_base$path'), headers: _authHdrs).timeout(const Duration(seconds: 20));
    return _list(_decode(r, label), key, label);
  }
  static Future<List<Map<String,dynamic>>> getFarmerListings() => _getList('/api/farmers/wholesaler/farmers/', 'farmers', 'Could not load farmers');
  static Future<List<Map<String,dynamic>>> getWarehouses() => _getList('/api/farmers/wholesaler/warehouses/', 'warehouses', 'Could not load warehouses');
  static Future<List<Map<String,dynamic>>> getOrders() => _getList('/api/farmers/wholesaler/orders/', 'orders', 'Could not load orders');
  static Future<List<Map<String,dynamic>>> getAvailableCrops() => _getList('/api/farmers/wholesaler/crops/', 'crops', 'Could not load crops');

  static Future<List<Map<String,dynamic>>> getInventory({String crop = ''}) async {
    await ensureFreshToken();
    final params = <String,String>{'page_size':'100'};
    if (crop.trim().isNotEmpty) params['crop'] = crop.trim();
    final uri = Uri.parse('$_base/api/farmers/wholesaler/inventory/').replace(queryParameters: params);
    final r = await http.get(uri, headers: _authHdrs).timeout(const Duration(seconds: 20));
    return _list(_decode(r, 'Could not load warehouse crop inventory'), 'inventory', 'Could not load warehouse crop inventory');
  }

  static Future<Map<String,dynamic>> getDashboard() async {
    await ensureFreshToken();
    final r = await http.get(Uri.parse('$_base/api/farmers/wholesaler/dashboard/'), headers: _authHdrs).timeout(const Duration(seconds: 20));
    final j = _decode(r, 'Could not load wholesaler dashboard');
    if (j is! Map) throw Exception('Dashboard returned an unexpected response.');
    final d = j['data'] is Map ? j['data'] : j;
    return Map<String,dynamic>.from(d as Map);
  }

  static Future<Map<String,dynamic>> getOrderDetail(int id) async {
    await ensureFreshToken();
    final r = await http.get(Uri.parse('$_base/api/farmers/wholesaler/orders/$id/'), headers: _authHdrs).timeout(const Duration(seconds: 20));
    final j = _decode(r, 'Could not load order details');
    if (j is Map) return Map<String,dynamic>.from(j['data'] is Map ? j['data'] : j);
    throw Exception('Order details returned an unexpected response.');
  }

  static Future<Map<String,dynamic>> updateOrder(int id, Map<String,dynamic> changes) async {
    await ensureFreshToken();
    final r = await http.patch(Uri.parse('$_base/api/farmers/wholesaler/orders/$id/'), headers: _authHdrs,
      body: jsonEncode(changes)).timeout(const Duration(seconds: 20));
    final j = _decode(r, 'Could not update order');
    if (j is Map) return Map<String,dynamic>.from(j['data'] is Map ? j['data'] : j);
    throw Exception('Order update returned an unexpected response.');
  }

  static Future<Map<String,dynamic>> createOrder({required int warehouseId, required String batchId,
    required double quantity, required String unit, required double offerPrice}) async {
    await ensureFreshToken();
    final r = await http.post(Uri.parse('$_base/api/farmers/wholesaler/orders/'), headers: _authHdrs,
      body: jsonEncode({'warehouse_id':warehouseId,'batch_id':batchId,'quantity':quantity,'unit':unit,'offer_price':offerPrice}))
      .timeout(const Duration(seconds: 20));
    final j = _decode(r, 'Could not create order');
    if (j is Map) return Map<String,dynamic>.from(j);
    throw Exception('Order creation returned an unexpected response.');
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  TRANSPORT SERVICE  —  /api/transport/
// ═══════════════════════════════════════════════════════════════════════════
class TransportService {
  static String get _base => AppEnv.apiBaseUrl;
  static String? _token;
  static String? _refresh;
  /// Public accessor — e.g. for the shipment-tracking action sheets
  /// (quality-check / pickup), which need to know which bearer token to
  /// submit a transport-recorded event with.
  static String? get token => _token;

  static Map<String,String> get _hdrs => {
    'Content-Type': 'application/json',
    'Accept':       'application/json',
    if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io'))
      'ngrok-skip-browser-warning': 'true',
  };
  static Map<String,String> get _authHdrs => {
    'Content-Type':  'application/json',
    'Accept':        'application/json',
    if (_base.contains('ngrok-free.dev') || _base.contains('ngrok.io'))
      'ngrok-skip-browser-warning': 'true',
    if (_token != null) 'Authorization': 'Bearer $_token',
  };

  static Map<String, dynamic> _normalizeProfile(dynamic raw) {
    if (raw is! Map) return <String, dynamic>{};
    final profile = Map<String, dynamic>.from(raw);
    for (final key in ['user', 'driver', 'transport', 'vehicle']) {
      final nested = profile[key];
      if (nested is Map) {
        for (final entry in Map<String, dynamic>.from(nested).entries) {
          if (profile[entry.key] == null) profile[entry.key] = entry.value;
        }
      }
    }
    final vehicles = profile['vehicles'];
    if (vehicles is List && vehicles.isNotEmpty && vehicles.first is Map) {
      final primaryVehicle = Map<String, dynamic>.from(vehicles.first as Map);
      for (final entry in primaryVehicle.entries) {
        if (profile[entry.key] == null) profile[entry.key] = entry.value;
      }
    }
    return profile;
  }

  /// POST /api/transport/register/
  static Future<Map<String,dynamic>> register({
    required String username,
    required String password,
    required String name,
    required String location,
    required String phone,
    required String email,
    required String licenseNumber,
    required String vehicleNumber,
    required String vehicleCategory,
    String vehicleName = '',
    num? capacity,
  }) async {
    final r = await http.post(
      Uri.parse('$_base/api/transport/register/'),
      headers: _hdrs,
      body: jsonEncode({
        'username':         username,
        'password':         password,
        'name':             name,
        'location':         location,
        'phone':            phone,
        'phone_number':     phone,
        'email':            email,
        'license_number':   licenseNumber,
        'vehicle_number':   vehicleNumber,
        'vehicle_category': vehicleCategory,
        if (vehicleName.trim().isNotEmpty) 'vehicle_name': vehicleName.trim(),
        if (capacity != null) 'capacity': capacity,
        'vehicles': [
          {
            'vehicle_number': vehicleNumber,
            'vehicle_category': vehicleCategory,
            if (vehicleName.trim().isNotEmpty) 'vehicle_name': vehicleName.trim(),
            if (capacity != null) 'capacity': capacity,
          }
        ],
      }),
    ).timeout(const Duration(seconds: 20));
    dynamic decoded;
    try { decoded = jsonDecode(r.body); } catch (_) { decoded = null; }
    if (r.statusCode < 200 || r.statusCode >= 300 || decoded is! Map) {
      final message = decoded is Map
          ? (decoded['error'] ?? decoded['detail'] ?? decoded['message'])?.toString()
          : null;
      throw Exception(message?.isNotEmpty == true
          ? message
          : 'Transport registration failed (HTTP ${r.statusCode}).');
    }
    final j = Map<String, dynamic>.from(decoded);
    _cacheTokens(j);
    return j;
  }

  /// POST /api/transport/login/
  /// Tries username first; if invalid credentials, retries with phone_number
  static Future<Map<String,dynamic>> login({
    required String credential,  // accepts username OR phone number
    required String password,
  }) async {
    // Try 1: send as username
    var r = await http.post(
      Uri.parse('$_base/api/transport/login/'),
      headers: _hdrs,
      body: jsonEncode({'username': credential, 'password': password}),
    ).timeout(const Duration(seconds: 20));
    dynamic decoded;
    try { decoded = jsonDecode(r.body); } catch (_) { decoded = null; }
    var j = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};

    // If invalid credentials and looks like a phone number, retry with phone_number field
    final failed = j['success'] == false ||
        r.statusCode == 400 || r.statusCode == 401;
    final looksLikePhone = RegExp(r'^\d{10,}$').hasMatch(credential);
    if (failed && looksLikePhone) {
      r = await http.post(
        Uri.parse('$_base/api/transport/login/'),
        headers: _hdrs,
        body: jsonEncode({
          'phone_number': credential,
          'phone': credential,
          'password': password,
        }),
      ).timeout(const Duration(seconds: 20));
      decoded = null;
      try { decoded = jsonDecode(r.body); } catch (_) {}
      j = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
    }

    _cacheTokens(j);
    if (r.statusCode < 200 || r.statusCode >= 300 || _token == null || _token!.isEmpty) {
      final message = j['error'] ?? j['detail'] ?? j['message'];
      throw Exception(message?.toString().isNotEmpty == true
          ? message.toString()
          : 'Transport login failed (HTTP ${r.statusCode}). Check username and password.');
    }
    return j;
  }

  /// GET /api/transport/profile/
  static Future<Map<String,dynamic>> getProfile() async {
    final r = await http.get(
        Uri.parse('$_base/api/transport/profile/'),
        headers: _authHdrs)
        .timeout(const Duration(seconds: 20));
    dynamic j;
    try { j = jsonDecode(r.body); } catch (_) { j = null; }
    if (r.statusCode >= 400) {
      final message = j is Map
          ? (j['error'] ?? j['detail'] ?? j['message'])?.toString()
          : null;
      throw Exception(message?.isNotEmpty == true
          ? message
          : 'Could not load transport profile (HTTP ${r.statusCode}).');
    }
    if (j is! Map) return <String, dynamic>{};
    dynamic profile = j['data'] ?? j['profile'] ?? j;
    if (profile is Map && profile['profile'] is Map) {
      profile = profile['profile'];
    }
    return _normalizeProfile(profile);
  }

  /// PATCH /api/transport/profile/
  static Future<Map<String,dynamic>> updateProfile(Map<String,dynamic> fields) async {
    final payload = <String, dynamic>{...fields};
    if (fields.containsKey('vehicle_number')) {
      payload['vehicles'] = [
        {
          'vehicle_number': fields['vehicle_number'],
          if (fields['vehicle_category'] != null)
            'vehicle_category': fields['vehicle_category'],
          if (fields['vehicle_name'] != null) 'vehicle_name': fields['vehicle_name'],
          if (fields['capacity'] != null) 'capacity': fields['capacity'],
        }
      ];
    }
    final r = await http.patch(
      Uri.parse('$_base/api/transport/profile/'),
      headers: _authHdrs,
      body: jsonEncode(payload),
    ).timeout(const Duration(seconds: 20));
    dynamic j;
    try { j = jsonDecode(r.body); } catch (_) { j = null; }
    if (r.statusCode >= 400) {
      final message = j is Map
          ? (j['error'] ?? j['detail'] ?? j['message'])?.toString()
          : null;
      throw Exception(message?.isNotEmpty == true
          ? message
          : 'Could not update transport profile (HTTP ${r.statusCode}).');
    }
    if (j is! Map) return <String, dynamic>{};
    dynamic profile = j['data'] ?? j['profile'] ?? j;
    if (profile is Map && profile['profile'] is Map) {
      profile = profile['profile'];
    }
    return _normalizeProfile(profile);
  }

  /// GET /api/farmers/transport/my-jobs/ — jobs assigned to this driver.
  static Future<List<Map<String, dynamic>>> getMyJobs() async {
    final r = await http.get(
      Uri.parse('$_base/api/farmers/transport/my-jobs/'),
      headers: _authHdrs,
    ).timeout(const Duration(seconds: 20));
    dynamic body;
    try {
      body = jsonDecode(r.body);
    } catch (_) {
      body = null;
    }
    if (r.statusCode >= 400) {
      final message = body is Map
          ? (body['error'] ?? body['detail'] ?? body['message'])?.toString()
          : null;
      throw Exception(message?.isNotEmpty == true
          ? message
          : 'Could not load transport jobs (HTTP ${r.statusCode}).');
    }
    if (body is List) {
      return body.whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row)).toList();
    }
    if (body is Map) {
      dynamic rows = body['data'] ?? body['results'] ?? body['jobs'];
      if (rows is Map) rows = rows['data'] ?? rows['results'] ?? rows['jobs'];
      if (rows is List) {
        return rows.whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row)).toList();
      }
    }
    return [];
  }

  /// POST /api/farmers/vehicle-availability/ for a logged-in transport driver.
  /// The backend resolves the driver's vehicle from the transport JWT.
  static Future<Map<String, dynamic>> setDriverVehicleAvailability({
    required String status,
    required String availableDate,
    required String availableFrom,
    required String availableTo,
    required String vehicleNumber,
  }) async {
    final r = await http.post(
      Uri.parse('$_base/api/farmers/vehicle-availability/'),
      headers: _authHdrs,
      body: jsonEncode({
        'status': status,
        'available_date': availableDate,
        'available_from': availableFrom,
        'available_to': availableTo,
        'vehicle_number': vehicleNumber,
      }),
    ).timeout(const Duration(seconds: 20));
    dynamic body;
    try { body = jsonDecode(r.body); } catch (_) { body = null; }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      final message = body is Map
          ? (body['error'] ?? body['detail'] ?? body['message'])?.toString()
          : null;
      throw Exception(message?.isNotEmpty == true
          ? message
          : 'Could not update vehicle availability (HTTP ${r.statusCode}).');
    }
    return body is Map ? Map<String, dynamic>.from(body) : <String, dynamic>{};
  }

  /// POST /api/farmers/token/refresh/
  static Future<void> refreshToken() async {
    if (_refresh == null) return;
    final r = await http.post(
      Uri.parse('$_base/api/farmers/token/refresh/'),
      headers: _hdrs,
      body: jsonEncode({'refresh': _refresh}),
    ).timeout(const Duration(seconds: 15));
    final j = jsonDecode(r.body) as Map<String,dynamic>;
    if (j['access'] is String) _token = j['access'];
  }

  /// POST /api/farmers/logout/
  static Future<void> logout() async {
    if (_refresh != null) {
      try {
        await http.post(Uri.parse('$_base/api/farmers/logout/'),
            headers: _authHdrs,
            body: jsonEncode({'refresh': _refresh}))
            .timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
    _token   = null;
    _refresh = null;
  }

  static void _cacheTokens(Map<String,dynamic> j) {
    dynamic data = j['data'] ?? j['tokens'] ?? j['auth'];
    if (data is Map && data['data'] is Map) data = data['data'];
    if (data is Map && data['tokens'] is Map) data = data['tokens'];
    final tokenMap = data is Map ? data : j;
    _token = (tokenMap['access'] ?? tokenMap['access_token'] ??
        j['access'] ?? j['access_token'])?.toString();
    _refresh = (tokenMap['refresh'] ?? tokenMap['refresh_token'] ??
        j['refresh'] ?? j['refresh_token'])?.toString();
  }
}
