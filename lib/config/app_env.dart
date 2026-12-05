import 'package:flutter/foundation.dart' show kIsWeb;

/// Reads configuration from compile-time --dart-define flags (secure, not in APK).
class AppEnv {
  AppEnv._();

  static const String openWeatherApiKey = String.fromEnvironment('OPENWEATHER_API_KEY', defaultValue: '');

  static const String agmarknetApiKey = String.fromEnvironment('AGMARKNET_API_KEY', defaultValue: '');

  static const String geminiApiKey = String.fromEnvironment('GEMINI_API_KEY', defaultValue: '');
  
  static bool get geminiConfigured => geminiApiKey.isNotEmpty;

  /// CropO Chatbot Backend (AskO text) — hosted Railway service.
  static const String chatbotBackendUrl = String.fromEnvironment('CHATBOT_BACKEND_URL',
      defaultValue: 'https://cropochatbot-production.up.railway.app');

  /// Google Places API key — used for Market & Storage nearby search.
  /// Set GOOGLE_PLACES_API_KEY in your .env file.
  static const String googlePlacesApiKey = String.fromEnvironment('GOOGLE_PLACES_API_KEY', defaultValue: '');

  /// Field Boundary Detector API base URL
  static String get fieldBoundaryBaseUrl =>
      _webSafeApi(const String.fromEnvironment('FIELD_BOUNDARY_BASE_URL',
          defaultValue: _defaultApi));

  /// Maharashtra admin boundaries — district / subdistrict / village lists
  /// and GeoJSON outlines for registration map guidance. CORS-open, no auth.
  static const String adminBoundaryBaseUrl = String.fromEnvironment(
    'ADMIN_BOUNDARY_BASE_URL',
    defaultValue: 'https://web-production-72a7.up.railway.app',
  );

  // Main farmer Django API (login / register / offers / notifications).
  // Matches cropo_fix hosted backends — not ngrok.
  static const _defaultApi =
      'https://cropeye-mobilebackend-production.up.railway.app';
  // Live CropO market analysis API (Gemini estimates via api.crop-o.com).
  static const _defaultMarketApi = 'https://api.crop-o.com';
  static const _defaultPlotLayer =
      'https://cropoappapis.up.railway.app';
  static const _defaultScanner = 'https://api.crop-o.com';
  static const _defaultWebApiProxy = 'http://127.0.0.1:8006';

  /// Optional Chrome-only CORS proxy (`python local_api_proxy_server.py` on
  /// :8006). **Off by default** so Network shows the real Railway /
  /// api.crop-o.com hosts. Opt in with `--dart-define=WEB_API_PROXY=1`
  /// only if the browser blocks CORS.
  static const String _webApiProxyUrl = String.fromEnvironment('WEB_API_PROXY_URL',
      defaultValue: _defaultWebApiProxy);

  static bool _useWebApiProxyFor(String url) {
    if (!kIsWeb) return false;
    const flag = String.fromEnvironment('WEB_API_PROXY', defaultValue: '0');
    final on = flag == '1' || flag == 'true' || flag == 'yes' || flag == 'on';
    if (!on) return false;
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.contains('ngrok') || host.contains('railway.app');
  }

  static String _webSafeApi(String url) {
    if (!_useWebApiProxyFor(url)) return url;
    return _webApiProxyUrl;
  }

  static String get apiBaseUrl =>
      _webSafeApi(const String.fromEnvironment('API_BASE_URL', defaultValue: _defaultApi));

  /// Gemini market analysis host (separate from farmer login/register).
  /// Not sent through the Chrome CORS proxy — that proxy only forwards to
  /// the farmer Django host (`API_BASE_URL`).
  static String get marketApiBaseUrl =>
      const String.fromEnvironment('MARKET_API_BASE_URL',
          defaultValue: _defaultMarketApi);

  /// Shared app gate from `ACCESS_TOKEN` in assets/app.env.
  /// Not a farmer login JWT. Same value as backend `ACCESS_TOKEN`.
  /// Used as `Authorization: Bearer …` on CropO Admin / plot-layer hosts
  /// (`PLOT_LAYER_BASE_URL`, soil, water, recommendations). Keep out of git.
  static const String accessToken = String.fromEnvironment('ACCESS_TOKEN', defaultValue: '');

  /// Mirrors backend `ENABLE_DOCS`. The Flutter client does not serve Swagger;
  /// kept so env stays in sync with the API host config.
  static bool get enableDocs {
    const v = String.fromEnvironment('ENABLE_DOCS', defaultValue: '');
    final lower = v.toLowerCase();
    return lower == '1' || lower == 'true' || lower == 'yes' || lower == 'on';
  }

  /// Auth headers for the farmer Django API (`API_BASE_URL`).
  ///
  /// [Authorization] is only the logged-in farmer JWT. Never put
  /// [accessToken] in Bearer here — Django SimpleJWT then returns
  /// "Given token not valid for any token type" on login.
  ///
  /// [X-Access-Token] (shared gate) is sent on **native** only. Chrome CORS
  /// for the farmer host does not allow that header name, so including it
  /// on web makes every login/plot call fail as "Unable to connect" even
  /// though the network is fine. Admin / plot-layer hosts use
  /// [adminApiAuthHeaders] (`Authorization: Bearer <ACCESS_TOKEN>`) instead.
  static Map<String, String> farmerApiAuthHeaders({String? farmerJwt}) {
    final farmer = farmerJwt?.trim() ?? '';
    final gate = accessToken;
    return {
      if (farmer.isNotEmpty) 'Authorization': 'Bearer $farmer',
      if (!kIsWeb && gate.isNotEmpty) 'X-Access-Token': gate,
      if (isNgrokUrl(directApiBaseUrl)) 'ngrok-skip-browser-warning': 'true',
    };
  }

  /// Auth headers for CropO Admin / hosted plot-layer APIs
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
    const raw = String.fromEnvironment('API_BASE_URL', defaultValue: _defaultApi);
    final trimmed = raw.trim();
    return trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }

  /// Offer / trial images always load from the current Django host
  /// ([directApiBaseUrl], e.g. the ngrok tunnel). Rewrites:
  /// - relative paths
  /// - Chrome CORS proxy (`127.0.0.1:8006`)
  /// - stale absolute hosts from the API (old Railway URLs in `image_url`)
  static String offerImageUrl(String url) {
    final trimmed = url.trim();
    final parsed = Uri.tryParse(trimmed);
    final base = Uri.parse(directApiBaseUrl);

    if (parsed == null || parsed.host.isEmpty) {
      final path = trimmed.startsWith('/') ? trimmed : '/$trimmed';
      return '$directApiBaseUrl$path';
    }

    final path = parsed.path.isEmpty ? '/' : parsed.path;
    final isOfferAsset = path.contains('/api/offers/') ||
        path.contains('trial-image') ||
        path.contains('/offers/image');
    final host = parsed.host.toLowerCase();
    final isLocalProxy = host == '127.0.0.1' || host == 'localhost';
    final alreadyOnCurrentHost =
        host == base.host.toLowerCase() &&
        parsed.scheme == base.scheme &&
        (parsed.hasPort ? parsed.port : null) ==
            (base.hasPort ? base.port : null);

    // Keep non-offer absolute URLs as-is; always pin offer/trial images
    // to the configured backend (ngrok / Railway override).
    if (!isOfferAsset && !isLocalProxy) return trimmed;
    if (alreadyOnCurrentHost && !isLocalProxy) return trimmed;

    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: path,
      query: parsed.hasQuery ? parsed.query : null,
    ).toString();
  }

  static const String soilParamApiUrl = String.fromEnvironment('SOIL_PARAM_API_URL', 
      defaultValue: _defaultPlotLayer);

  /// Grapes Admin — the REAL growth-stage engine the production web app
  /// (useGrapesStage / CropStageValue) actually reads from. A different
  /// service entirely from plotLayerBaseUrl above — that one is a real,
  /// working, Swagger-documented endpoint, but isn't what computes a
  /// vineyard's actual current stage; this one is.
  static const String grapesAdminBaseUrl = String.fromEnvironment('GRAPES_ADMIN_BASE_URL',
      defaultValue: 'https://cropeye-grapes-admin-production.up.railway.app');

  // FACE_AUTH_URL removed — was dead config; face_auth_screen.dart already
  // correctly calls AppEnv.apiBaseUrl directly for its endpoints
  // (/api/farmers/face/...), which now points to the consolidated local
  // address below anyway.

  /// Daily farm notifications backend — device-token, inbox, preferences.
  /// Defaults to the mobile backend if NOTIFICATIONS_API_BASE_URL
  /// isn't set for some reason.
  static String get notificationsApiBaseUrl =>
      _webSafeApi(const String.fromEnvironment('NOTIFICATIONS_API_BASE_URL',
          defaultValue: _defaultApi));

  /// SAR Index Mapping API — recommendations, soil moisture, plot layers, NPK.
  /// Hosted Railway FastAPI. Chrome talks to it directly (do not send it
  /// through the Django ngrok proxy).
  static const String plotLayerBaseUrl = String.fromEnvironment('PLOT_LAYER_BASE_URL', 
      defaultValue: _defaultPlotLayer);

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
  static const String plantHealthApiUrl = String.fromEnvironment('PLANT_HEALTH_API_URL', 
      defaultValue: 'https://api.crop-o.com');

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
      const proxy = String.fromEnvironment('FRUIT_PROXY_BASE_URL', defaultValue: '');
      if (proxy.isNotEmpty) return proxy;
    }
    return const String.fromEnvironment('HF_SCANNER_BASE_URL', defaultValue: _defaultScanner);
  }

  static String geminiGenerateContentUrl(
      {String model = 'gemini-2.5-flash'}) {
    final key = geminiApiKey;
    return 'https://generativelanguage.googleapis.com/v1beta/models/'
        '$model:generateContent?key=${Uri.encodeQueryComponent(key)}';
  }
  /// Google Cloud Text-to-Speech API key (Neural2/WaveNet realistic voices)
  /// Add GOOGLE_TTS_API_KEY to your .env file
  static const String googleTtsApiKey = String.fromEnvironment('GOOGLE_TTS_API_KEY', defaultValue: '');
  static bool get googleTtsConfigured => googleTtsApiKey.isNotEmpty;

  /// Sarvam AI Text-to-Speech (bulbul:v3) — primary TTS for Assist.
  /// Add SARVAM_API_KEY to your .env file. NEVER hardcode the key in source.
  static const String sarvamApiKey = String.fromEnvironment('SARVAM_API_KEY', defaultValue: '');
  static bool get sarvamConfigured => sarvamApiKey.isNotEmpty;

  /// Full-quality onboarding hero WebP URL (CDN / first-run download).
  /// When set, the ~64 MB clip is fetched once and cached — not shipped in
  /// the base APK. Leave empty to use the bundled `CropO GIF.webp` asset.
  static const String cropoHeroUrl =
      String.fromEnvironment('CROPO_HERO_URL', defaultValue: '');

}
