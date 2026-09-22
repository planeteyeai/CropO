import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Reads configuration loaded via [dotenv.load] in [main].
class AppEnv {
  AppEnv._();

  static String? _trimmed(String key) {
    if (!dotenv.isInitialized) return null;
    final v = dotenv.env[key];
    if (v == null) return null;
    final t = v.trim();
    // Treat placeholder values as unset — injected by CI with real secrets
    if (t.isEmpty || t == 'PLACEHOLDER' || t == 'YOUR_KEY_HERE') return null;
    return t;
  }

  static String get openWeatherApiKey => _trimmed('OPENWEATHER_API_KEY') ?? '';

  static String get agmarknetApiKey => _trimmed('AGMARKNET_API_KEY') ?? '';

  static String get geminiApiKey => _trimmed('GEMINI_API_KEY') ?? '';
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
      _trimmed('FIELD_BOUNDARY_BASE_URL') ??
      'https://kim-temperature-seller-benefits.trycloudflare.com';

  // Was pointing at an old onrender.com URL — never actually used at
  // runtime since every .env file sets API_BASE_URL explicitly, but kept
  // stale/wrong here would confuse anyone who encounters it later.
  static const _defaultApi =
      'https://cropeye-mobilebackend-production.up.railway.app';
  static const _defaultPlotLayer ='https://cropoappapis.up.railway.app';
  static const _defaultScanner = 'https://api.crop-o.com';

  static String get apiBaseUrl => _trimmed('API_BASE_URL') ?? _defaultApi;

  static String get chatbotUrl =>
      _trimmed('CHATBOT_URL') ?? 'https://planetdevm-mobile-chatbot.hf.space';

  static String get soilParamApiUrl =>
      _trimmed('SOIL_PARAM_API_URL') ?? 'https://cropoappapis.up.railway.app';

  // FACE_AUTH_URL removed — was dead config; face_auth_screen.dart already
  // correctly calls AppEnv.apiBaseUrl directly for its endpoints
  // (/api/farmers/face/...), which now points to the consolidated local
  // address below anyway.

  /// Daily farm notifications backend — device-token, inbox, preferences.
  /// Defaults to the real hosted backend if NOTIFICATIONS_API_BASE_URL
  /// isn't set for some reason.
  static String get notificationsApiBaseUrl =>
      _trimmed('NOTIFICATIONS_API_BASE_URL') ??
      'https://cropeye-mobilebackend-production.up.railway.app';

  static String get plotLayerBaseUrl =>
      _trimmed('PLOT_LAYER_BASE_URL') ?? _defaultPlotLayer;

  /// AI Scan (plant health) backend — a separate service from the
  /// PLOT_LAYER_BASE_URL / Railway APIs used everywhere else. Confirmed
  /// directly: this is NOT on Railway, it's its own hosted API.
  static String get plantHealthApiUrl =>
      _trimmed('PLANT_HEALTH_API_URL') ?? 'https://api.crop-o.com';

  static String get scannerApiBase =>
      _trimmed('HF_SCANNER_BASE_URL') ?? _defaultScanner;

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
