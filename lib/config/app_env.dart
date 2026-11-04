import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Reads configuration loaded via [dotenv.load] in [main].
class AppEnv {
  AppEnv._();

  static String? _trimmed(String key) {
    if (!dotenv.isInitialized) return null;
    final v = dotenv.env[key];
    if (v == null) return null;
    final t = v.trim();
    if (t.isEmpty) return null;
    // Treats an unfilled "REPLACE_WITH_..." placeholder as unset rather
    // than a real value — without this, a stray placeholder left in
    // assets/app.env gets used verbatim as a literal URL segment (this
    // exact bug happened: a request went out to
    // ".../REPLACE_WITH_API_BASE_URL/api/farmers/login/" and 404'd,
    // since dotenv has no concept of "this looks unfilled" on its own).
    // Falling back to the real default here is strictly safer than
    // silently trying to hit a URL that was never a real host.
    if (t.startsWith('REPLACE_WITH_')) return null;
    return t;
  }

  static String get openWeatherApiKey => _trimmed('OPENWEATHER_API_KEY') ?? '';

  static String get agmarknetApiKey => _trimmed('AGMARKNET_API_KEY') ?? '';

  static String get geminiApiKey {
    final k = _trimmed('GEMINI_API_KEY') ?? '';
    return (k == 'PLACEHOLDER' || k == 'YOUR_KEY_HERE') ? '' : k;
  }
  static bool get geminiConfigured => geminiApiKey.isNotEmpty;

  /// CropO Chatbot Backend — FastAPI service with Redis-cached context and
  /// SSE-streamed responses. Local/ngrok for now; will move to a hosted
  /// URL later, same as the other backends this app has migrated.
  static String get chatbotBackendUrl =>
      _trimmed('CHATBOT_BACKEND_URL') ?? 'https://cropochatbot-production.up.railway.app';

  /// Google Places API key — used for Market & Storage nearby search.
  /// Set GOOGLE_PLACES_API_KEY in your .env file.
  static String get googlePlacesApiKey =>
      _trimmed('GOOGLE_PLACES_API_KEY') ?? '';

  /// Field Boundary Detector API base URL
  static String get fieldBoundaryBaseUrl =>
      _webSafeApi(_trimmed('FIELD_BOUNDARY_BASE_URL') ??
          'https://cropeye-mobilebackend-production.up.railway.app');

  // Hosted farmer Django API (Railway). assets/app.env usually overrides.
  static const _defaultApi =
      'https://cropeye-mobilebackend-production.up.railway.app';
  static const _defaultPlotLayer =
      'https://cropoappapis.up.railway.app';
  static const _defaultScanner = 'https://api.crop-o.com';
  static const _defaultWebApiProxy = 'http://127.0.0.1:8006';

  /// Chrome cannot call ngrok-free.dev directly: the skip-interstitial
  /// header is not in the API's Access-Control-Allow-Headers list, so
  /// login/offers preflight fails. Flutter web therefore talks to the
  /// local CORS proxy (`python local_api_proxy_server.py`) which adds
  /// that header server-side. Phones never use this.
  static String get _webApiProxyUrl =>
      _trimmed('WEB_API_PROXY_URL') ?? _defaultWebApiProxy;

  static bool _useWebApiProxyFor(String url) {
    if (!kIsWeb) return false;
    final flag = _trimmed('WEB_API_PROXY');
    if (flag == '0' || flag == 'false' || flag == 'off') return false;
    if (_trimmed('WEB_API_PROXY_URL') != null) return true;
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.contains('ngrok');
  }

  static String _webSafeApi(String url) {
    if (!_useWebApiProxyFor(url)) return url;
    return _webApiProxyUrl;
  }

  static String get apiBaseUrl =>
      _webSafeApi(_trimmed('API_BASE_URL') ?? _defaultApi);

  /// Shared app gate from `ACCESS_TOKEN` in assets/app.env.
  /// Not a farmer login JWT. Same value as backend `ACCESS_TOKEN`.
  /// Used as `Authorization: Bearer …` on CropEye Admin / plot-layer hosts
  /// (`PLOT_LAYER_BASE_URL`, soil, water, recommendations). Keep out of git.
  static String get accessToken => _trimmed('ACCESS_TOKEN') ?? '';

  /// Mirrors backend `ENABLE_DOCS`. The Flutter client does not serve Swagger;
  /// kept so env stays in sync with the API host config.
  static bool get enableDocs {
    final v = (_trimmed('ENABLE_DOCS') ?? '').toLowerCase();
    return v == '1' || v == 'true' || v == 'yes' || v == 'on';
  }

  /// Auth headers for the farmer Django API (`API_BASE_URL`).
  ///
  /// [Authorization] is only the logged-in farmer JWT. Never put
  /// [accessToken] in Bearer here — Django SimpleJWT then returns
  /// "Given token not valid for any token type" on login.
  ///
  /// The shared gate is still sent as [X-Access-Token] when set (farmer
  /// host gate). Admin / plot-layer hosts use [adminApiAuthHeaders] instead.
  static Map<String, String> farmerApiAuthHeaders({String? farmerJwt}) {
    final farmer = farmerJwt?.trim() ?? '';
    final gate = accessToken;
    return {
      if (farmer.isNotEmpty) 'Authorization': 'Bearer $farmer',
      if (gate.isNotEmpty) 'X-Access-Token': gate,
    };
  }

  /// Auth headers for CropEye Admin / hosted plot-layer APIs
  /// (`plotLayerBaseUrl`, soil NPK, water-remain, recommendations, tiles).
  ///
  /// After farmer login, these hosts still authorize with the static
  /// [accessToken], not the farmer JWT:
  /// `Authorization: Bearer <ACCESS_TOKEN>`.
  static Map<String, String> adminApiAuthHeaders([String? url]) {
    final target = url ?? plotLayerBaseUrl;
    final gate = accessToken;
    return {
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      if (gate.isNotEmpty) 'Authorization': 'Bearer $gate',
      if (isNgrokUrl(target)) 'ngrok-skip-browser-warning': 'true',
    };
  }

  /// Farmer API host from env — always the ngrok/Railway URL, never the
  /// Chrome CORS proxy. Offer images must load from here.
  static String get directApiBaseUrl {
    final raw = (_trimmed('API_BASE_URL') ?? _defaultApi).trim();
    return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
  }

  /// Offer photos live on the Django host. If a URL was rewritten to the
  /// local Chrome proxy (`http://127.0.0.1:8006/api/offers/image/`), put
  /// it back on [directApiBaseUrl].
  static String offerImageUrl(String url) {
    final parsed = Uri.tryParse(url.trim());
    if (parsed == null || parsed.host.isEmpty) {
      final base = directApiBaseUrl;
      final path = url.startsWith('/') ? url : '/$url';
      return '$base$path';
    }
    final host = parsed.host.toLowerCase();
    final isLocalProxy = host == '127.0.0.1' || host == 'localhost';
    if (!isLocalProxy) return url;
    final base = Uri.parse(directApiBaseUrl);
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: parsed.path,
      query: parsed.hasQuery ? parsed.query : null,
    ).toString();
  }

  static String get chatbotUrl =>
      _trimmed('CHATBOT_URL') ?? 'https://planetdevm-mobile-chatbot.hf.space';

  static String get soilParamApiUrl =>
      _trimmed('SOIL_PARAM_API_URL') ?? _defaultPlotLayer;

  /// Grapes Admin — the REAL growth-stage engine the production web app
  /// (useGrapesStage / CropStageValue) actually reads from. A different
  /// service entirely from plotLayerBaseUrl above — that one is a real,
  /// working, Swagger-documented endpoint, but isn't what computes a
  /// vineyard's actual current stage; this one is.
  static String get grapesAdminBaseUrl =>
      _trimmed('GRAPES_ADMIN_BASE_URL') ??
      'https://cropeye-grapes-admin-production.up.railway.app';

  // FACE_AUTH_URL removed — was dead config; face_auth_screen.dart already
  // correctly calls AppEnv.apiBaseUrl directly for its endpoints
  // (/api/farmers/face/...), which now points to the consolidated local
  // address below anyway.

  /// Daily farm notifications backend — device-token, inbox, preferences.
  /// Defaults to the mobile backend if NOTIFICATIONS_API_BASE_URL
  /// isn't set for some reason.
  static String get notificationsApiBaseUrl =>
      _webSafeApi(_trimmed('NOTIFICATIONS_API_BASE_URL') ??
          'https://cropeye-mobilebackend-production.up.railway.app');

  /// SAR Index Mapping API — recommendations, soil moisture, plot layers, NPK.
  /// Hosted Railway FastAPI. Chrome talks to it directly (do not send it
  /// through the Django ngrok proxy).
  static String get plotLayerBaseUrl =>
      _trimmed('PLOT_LAYER_BASE_URL') ?? _defaultPlotLayer;

  static bool isNgrokUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.contains('ngrok');
  }

  /// Headers for Admin / plot-layer HTTP calls (includes Bearer ACCESS_TOKEN).
  /// Prefer [adminApiAuthHeaders]; this alias keeps existing call sites working.
  static Map<String, String> jsonHeaders([String? url]) =>
      adminApiAuthHeaders(url);

  /// AI Scan (plant health) backend — a separate service from the
  /// PLOT_LAYER_BASE_URL / Railway APIs used everywhere else. Confirmed
  /// directly: this is NOT on Railway, it's its own hosted API.
  static String get plantHealthApiUrl =>
      _trimmed('PLANT_HEALTH_API_URL') ?? 'https://api.crop-o.com';

  /// CROPO CAM (fruit / grape counter) server. Same host on every platform:
  /// HF_SCANNER_BASE_URL, i.e. https://api.crop-o.com.
  ///
  /// It used to be forced to a LOCAL proxy (http://localhost:3001/api/fruit)
  /// whenever the app ran in Chrome. If that proxy wasn't running, every scan
  /// failed with "Unable to connect" even though the real server was up.
  /// The proxy is now opt-in: it is used on web only when
  /// FRUIT_PROXY_BASE_URL is explicitly set in assets/app.env (needed only if
  /// the server does not send CORS headers for browsers).
  static String get scannerApiBase {
    if (kIsWeb) {
      final proxy = _trimmed('FRUIT_PROXY_BASE_URL');
      if (proxy != null) return proxy;
    }
    return _trimmed('HF_SCANNER_BASE_URL') ?? _defaultScanner;
  }

  static String geminiGenerateContentUrl(
      {String model = 'gemini-2.5-flash'}) {
    final key = geminiApiKey;
    return 'https://generativelanguage.googleapis.com/v1beta/models/'
        '$model:generateContent?key=${Uri.encodeQueryComponent(key)}';
  }
  /// Google Cloud Text-to-Speech API key (Neural2/WaveNet realistic voices)
  /// Add GOOGLE_TTS_API_KEY to your .env file
  static String get googleTtsApiKey => _trimmed('GOOGLE_TTS_API_KEY') ?? '';
  static bool get googleTtsConfigured => googleTtsApiKey.isNotEmpty;

  /// Sarvam AI Text-to-Speech (bulbul:v3) — primary TTS for Assist.
  /// Add SARVAM_API_KEY to your .env file. NEVER hardcode the key in source.
  static String get sarvamApiKey => _trimmed('SARVAM_API_KEY') ?? '';
  static bool get sarvamConfigured => sarvamApiKey.isNotEmpty;

}
