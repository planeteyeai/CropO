import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Reads configuration loaded via [dotenv.load] in [main].
class AppEnv {
  AppEnv._();

  static String? _trimmed(String key) {
    if (!dotenv.isInitialized) return null;
    final v = dotenv.env[key];
    if (v == null) return null;
    final t = v.trim();
    return t.isEmpty ? null : t;
  }

  static String get openWeatherApiKey => _trimmed('OPENWEATHER_API_KEY') ?? '';

  static String get agmarknetApiKey => _trimmed('AGMARKNET_API_KEY') ?? '';

  static String get geminiApiKey {
    final k = _trimmed('GEMINI_API_KEY') ?? '';
    return (k == 'PLACEHOLDER' || k == 'YOUR_KEY_HERE') ? '' : k;
  }
  static bool get geminiConfigured => geminiApiKey.isNotEmpty;

  /// Google Places API key — used for Market & Storage nearby search.
  /// Set GOOGLE_PLACES_API_KEY in your .env file.
  static String get googlePlacesApiKey =>
      _trimmed('GOOGLE_PLACES_API_KEY') ?? '';

  /// Field Boundary Detector API base URL
  static String get fieldBoundaryBaseUrl =>
      _trimmed('FIELD_BOUNDARY_BASE_URL') ??
      'https://kim-temperature-seller-benefits.trycloudflare.com';

  static const _defaultApi =
      'https://cropeye-mobilebackend.onrender.com';
  static const _defaultPlotLayer ='https://cropoappapis.up.railway.app';
  static const _defaultScanner =
      'https://planeteyefarm12-fruit-grape-counter.hf.space';

  static String get apiBaseUrl => _trimmed('API_BASE_URL') ?? _defaultApi;

  static String get chatbotUrl =>
      _trimmed('CHATBOT_URL') ?? 'https://planetdevm-mobile-chatbot.hf.space';

  static String get soilParamApiUrl =>
      _trimmed('SOIL_PARAM_API_URL') ?? 'https://cropoappapis.up.railway.app';

  static String get faceAuthUrl =>
      _trimmed('FACE_AUTH_URL') ?? 'http://192.168.42.58:5000';

  /// Daily farm notifications backend — device-token, inbox, preferences.
  /// Defaults to a local dev-machine LAN IP for testing; point this at the
  /// deployed backend URL once that's live.
  static String get notificationsApiBaseUrl =>
      _trimmed('NOTIFICATIONS_API_BASE_URL') ?? 'http://192.168.42.54:8001';

  static String get plotLayerBaseUrl =>
      _trimmed('PLOT_LAYER_BASE_URL') ?? _defaultPlotLayer;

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
