import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../config/app_env.dart';
import '../constants/app_constants.dart';
import '../screens/alert_feed_screen.dart';
import '../services/weather_service.dart';
import '../services/soil_param_api.dart';
import '../services/water_remain_api.dart';
import '../services/plot_layer_api.dart';
import '../services/fertilizer_schedule_service.dart';
import '../services/diary_service.dart';
import '../main.dart' show appLocale;

import 'tx.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  ASKO — Floating Farm AI Chatbot
//
//  • Floating button on the LEFT side using the AskO GIF
//  • Opens an attractive bottom sheet chatbot panel
//  • Fetches live soil, weather, alerts context before calling Gemini
//  • Gemini 2.5 Flash answers farming questions with remedies, causes, etc.
// ═══════════════════════════════════════════════════════════════════════════

class AskOFloatingButton extends StatefulWidget {
  final FieldModel field;
  final WeatherData? weather;
  final List<ActionableAlert> alerts;

  const AskOFloatingButton({
    super.key,
    required this.field,
    this.weather,
    this.alerts = const [],
  });

  @override
  State<AskOFloatingButton> createState() => _AskOFloatingButtonState();
}

class _AskOFloatingButtonState extends State<AskOFloatingButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseCtrl;
  late Animation<double> _pulseAnim;
  bool _isOpen = false;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1800))
      ..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 1.0, end: 1.08).animate(
        CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  void _openChat() {
    if (_isOpen) return;
    setState(() => _isOpen = true);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.35),
      builder: (_) => AskOSheet(
        field: widget.field,
        weather: widget.weather,
        alerts: widget.alerts,
      ),
    ).whenComplete(() {
      if (mounted) setState(() => _isOpen = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _openChat,
      child: AnimatedBuilder(
        animation: _pulseAnim,
        builder: (_, child) => Transform.scale(
          scale: _isOpen ? 1.0 : _pulseAnim.value,
          child: child,
        ),
        child: Image.asset(
          'assets/images/asko_chatbot.gif',
          width: 72,
          height: 72,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
//  CHAT SHEET
// ─────────────────────────────────────────────────────────────────────────
class AskOSheet extends StatefulWidget {
  final FieldModel field;
  final WeatherData? weather;
  final List<ActionableAlert> alerts;

  const AskOSheet({super.key, 
    required this.field,
    this.weather,
    this.alerts = const [],
  });

  @override
  State<AskOSheet> createState() => _AskOSheetState();
}

class _AskOSheetState extends State<AskOSheet>
    with SingleTickerProviderStateMixin {
  final List<_AskOMessage> _messages = [];
  final TextEditingController _ctrl = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _loading = false;
  bool _contextLoaded = false;
  Uint8List? _attachedImage;
  String? _attachedImageName;
  String _soilSummary      = '';
  String _waterSummary     = '';
  String _etSummary        = '';
  String _ndviSummary      = '';
  String _soilMoistureSummary = '';

  // ── Voice / Language ──────────────────────────────────────────────────
  // Primary: Google Cloud TTS Neural2 (realistic)
  // Fallback: flutter_tts device engine
  final FlutterTts _tts = FlutterTts();          // fallback only
  final AudioPlayer _audioPlayer = AudioPlayer(); // for Google TTS mp3 playback
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _listening = false;
  bool _ttsPlaying = false;
  String _speakingMsgId = '';
  String _selectedLang = 'en-IN'; // default English

  static const Map<String, String> _languages = {
    'EN': 'en-IN',
    'हिं': 'hi-IN',
    'मर': 'mr-IN',
    'ಕನ': 'kn-IN',
    'தமி': 'ta-IN',
  };

  // Gemini TTS voice names are in _geminiVoiceForLang()
  late AnimationController _typingCtrl;

  // Colour palette
  static const _blue     = Color(0xFF1565C0);
  static const _green    = Color(0xFF2E7D32);
  static const _bgLight  = Color(0xFFF0F6FF);
  static const _bgDark   = Color(0xFF0D1B2A);

  // Quick prompts
  static const _quickPrompts = [
    ('🌧️', 'Rain today?'),
    ('🌱', 'Crop health?'),
    ('🪲', 'Pest risk?'),
    ('💧', 'Water status?'),
    ('🌿', 'Fertilizer?'),
    ('📍', 'How to use AI CAM?'),
    ('🗺️', 'How to see NDVI?'),
    ('🔬', 'Soil NPK?'),
  ];

  // Contextual follow-up suggestions, refreshed after every answer — see
  // _extractFollowUps(). Empty until the first reply arrives, at which
  // point the suggestion row switches from the static defaults above to
  // these relevant, conversation-aware questions.
  List<String> _followUps = [];

  // One value per chat-sheet-open, not per message — matches how the
  // backend's session_id is meant to group a conversation. No uuid
  // package in this project, so this follows the same lightweight
  // unique-id pattern already used elsewhere (diary entry ids etc.)
  // rather than adding a new dependency for one field.
  late final String _sessionId =
      'askO_${DateTime.now().microsecondsSinceEpoch}_${widget.field.id}';

  @override
  void initState() {
    super.initState();
    // Start AskO in whichever language the farmer has already picked for
    // the rest of the app, instead of always defaulting to English —
    // otherwise switching the app's language never actually reaches the
    // chatbot until the farmer also manually re-picks it in here.
    const localeToLang = {
      'hi': 'hi-IN', 'mr': 'mr-IN', 'kn': 'kn-IN', 'ta': 'ta-IN', 'en': 'en-IN',
    };
    _selectedLang = localeToLang[appLocale.value.languageCode] ?? 'en-IN';
    _typingCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat();
    _initVoice();
    _addWelcome();
    _loadContext();
    _prefetchPlotTelemetry();
  }

  /// Warms the new chatbot backend's Redis cache for this plot before the
  /// farmer sends their first message, so the very first reply can come
  /// back with "freshness": "FRESH" instead of the backend having to
  /// fetch everything cold on that first request. Fire-and-forget —
  /// genuinely non-critical if this fails or is slow; _sendViaBackend
  /// still works fine without it, just potentially slower on message 1.
  Future<void> _prefetchPlotTelemetry() async {
    try {
      await http.post(
        Uri.parse('${AppEnv.chatbotBackendUrl}/api/plots/load'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'plot_id': widget.field.id}),
      ).timeout(const Duration(seconds: 20));
    } catch (_) {
      // Non-fatal — see doc comment above.
    }
  }

  Future<void> _initVoice() async {
    await _speech.initialize();
    // Get available voices and pick the most natural-sounding one per language
    await _tts.setLanguage(_selectedLang);
    await _tts.setSpeechRate(0.42);   // slightly slower = more natural
    await _tts.setVolume(1.0);
    await _tts.setPitch(0.95);        // slightly lower pitch = warmer voice
    // On Android: prefer neural/enhanced voices when available
    try {
      final voices = await _tts.getVoices as List?;
      if (voices != null) {
        // Prefer voices with 'neural', 'enhanced', 'premium', 'wavenet' in name
        final preferred = voices.where((v) {
          final name = (v['name'] as String? ?? '').toLowerCase();
          final lang = (v['locale'] as String? ?? '').toLowerCase();
          return lang.startsWith(_selectedLang.toLowerCase().substring(0, 2)) &&
              (name.contains('neural') ||
               name.contains('enhanced') ||
               name.contains('premium') ||
               name.contains('wavenet') ||
               name.contains('google'));
        }).toList();
        if (preferred.isNotEmpty) {
          await _tts.setVoice({
            'name': preferred.first['name'],
            'locale': preferred.first['locale'],
          });
        }
      }
    } catch (_) {} // voices API not always available on web
    _tts.setCompletionHandler(() {
      if (mounted) setState(() { _ttsPlaying = false; _speakingMsgId = ''; });
    });
  }

  /// Switch language and reload best voice for that language
  Future<void> _setLanguage(String langCode) async {
    setState(() => _selectedLang = langCode);
    await _tts.stop();
    await _tts.setLanguage(langCode);
    await _tts.setSpeechRate(0.42);
    await _tts.setPitch(0.95);
    // Re-pick best voice for new language
    try {
      final voices = await _tts.getVoices as List?;
      if (voices != null) {
        final preferred = voices.where((v) {
          final name = (v['name'] as String? ?? '').toLowerCase();
          final lang = (v['locale'] as String? ?? '').toLowerCase();
          return lang.startsWith(langCode.toLowerCase().substring(0, 2)) &&
              (name.contains('neural') || name.contains('enhanced') ||
               name.contains('premium') || name.contains('wavenet') ||
               name.contains('google'));
        }).toList();
        if (preferred.isNotEmpty) {
          await _tts.setVoice({
            'name': preferred.first['name'],
            'locale': preferred.first['locale'],
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _speak(String text, String msgId) async {
    if (_ttsPlaying && _speakingMsgId == msgId) {
      await _audioPlayer.stop();
      await _tts.stop();
      setState(() { _ttsPlaying = false; _speakingMsgId = ''; });
      return;
    }
    await _audioPlayer.stop();
    await _tts.stop();

    // Clean markdown for speech
    final clean = text
        .replaceAll(RegExp(r'[*#•]+'), '')
        .replaceAll(RegExp(r'[\[\]()]+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (clean.isEmpty) return;

    setState(() { _ttsPlaying = true; _speakingMsgId = msgId; });

    // ── Sarvam AI TTS (bulbul:v3) — PRIMARY ─────────────────────────────
    // Natural Indian-language voices. Falls through to Gemini TTS, then
    // flutter_tts, if Sarvam isn't configured or the request fails.
    final sarvamKey = AppEnv.sarvamApiKey;
    if (sarvamKey.isNotEmpty) {
      try {
        // Sarvam caps text at 1500 chars per request — truncate safely
        // rather than fail outright on a long assistant reply.
        final sarvamText = clean.length > 1500 ? clean.substring(0, 1500) : clean;
        final url = Uri.parse('https://api.sarvam.ai/text-to-speech');
        final resp = await http.post(url,
          headers: {
            'Content-Type': 'application/json',
            'api-subscription-key': sarvamKey,
          },
          body: jsonEncode({
            'text': sarvamText,
            'target_language_code': _selectedLang,
            'speaker': _sarvamVoiceForLang(_selectedLang),
            'model': 'bulbul:v3',
            'pace': 1,
            'speech_sample_rate': 22050,
          }),
        ).timeout(const Duration(seconds: 25));

        if (resp.statusCode == 200) {
          final j = jsonDecode(resp.body) as Map<String, dynamic>;
          // Sarvam returns a list of base64-encoded audio chunks.
          final audios = j['audios'] as List?;
          final b64 = audios?.firstOrNull as String?;
          if (b64 != null && b64.isNotEmpty) {
            final audioBytes = base64Decode(b64);
            await _audioPlayer.play(BytesSource(audioBytes));
            _audioPlayer.onPlayerComplete.first.then((_) {
              if (mounted) setState(() { _ttsPlaying = false; _speakingMsgId = ''; });
            });
            return; // ✓ Sarvam TTS played successfully
          }
        } else {
          debugPrint('[Sarvam TTS] HTTP ${resp.statusCode}: ${resp.body}');
        }
      } catch (e) {
        debugPrint('[Sarvam TTS] exception: $e');
      } // fall through to Gemini TTS below
    }

    // ── Gemini 2.5 Flash TTS (free, same API key, realistic voices) ───────
    // Uses existing GEMINI_API_KEY — no extra billing or setup needed.
    final geminiKey = AppEnv.geminiApiKey;
    if (geminiKey.isNotEmpty) {
      try {
        // Pick voice name based on language
        // Gemini TTS supports natural multilingual voices
        final voiceName = _geminiVoiceForLang(_selectedLang);
        final url = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/'
          'gemini-2.5-flash-preview-tts:generateContent?key=$geminiKey',
        );
        final resp = await http.post(url,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'contents': [{'parts': [{'text': clean}]}],
            'generationConfig': {
              'responseModalities': ['AUDIO'],
              'speechConfig': {
                'voiceConfig': {
                  'prebuiltVoiceConfig': {'voiceName': voiceName},
                },
              },
            },
          }),
        ).timeout(const Duration(seconds: 20));

        if (resp.statusCode == 200) {
          final j = jsonDecode(resp.body) as Map<String, dynamic>;
          final parts = (j['candidates'] as List?)
              ?.firstOrNull?['content']?['parts'] as List?;
          final audioData = parts?.firstOrNull?['inlineData']?['data'] as String?;
          if (audioData != null) {
            final audioBytes = base64Decode(audioData);
            await _audioPlayer.play(BytesSource(audioBytes));
            _audioPlayer.onPlayerComplete.first.then((_) {
              if (mounted) setState(() { _ttsPlaying = false; _speakingMsgId = ''; });
            });
            return; // ✓ Gemini TTS played successfully
          }
        }
      } catch (_) {} // fall through to flutter_tts
    }

    // ── Fallback: device flutter_tts (always works, less realistic) ───────
    await _tts.setLanguage(_selectedLang);
    _tts.setCompletionHandler(() {
      if (mounted) setState(() { _ttsPlaying = false; _speakingMsgId = ''; });
    });
    await _tts.speak(clean);
  }

  /// Pick a natural Sarvam bulbul:v3 speaker per language. 'shubh' (used in
  /// your sample) is a warm male Hindi voice; mapped sensibly for the other
  /// 3 languages this app supports.
  String _sarvamVoiceForLang(String lang) {
    switch (lang) {
      case 'hi-IN': return 'shubh';   // warm male, Hindi
      case 'mr-IN': return 'manisha'; // natural female, handles Marathi well
      case 'kn-IN': return 'arya';    // clear female, Kannada
      case 'ta-IN': return 'anushka'; // TODO: verify Sarvam's actual Tamil-specific voice name and swap in
      case 'en-IN': return 'anushka'; // natural Indian-English female
      default:      return 'anushka';
    }
  }

  /// Pick the best Gemini TTS built-in voice for each language.
  /// Gemini voices: Zephyr, Puck, Charon, Kore, Fenrir, Aoede, Orbit, Vega etc.
  /// For Indian languages, Gemini auto-transliterates — we just pick a warm voice.
  String _geminiVoiceForLang(String lang) {
    switch (lang) {
      case 'hi-IN': return 'Kore';    // warm female, works well for Hindi
      case 'mr-IN': return 'Aoede';   // natural female, handles Devanagari
      case 'kn-IN': return 'Orbit';   // clear, handles Kannada script
      case 'ta-IN': return 'Orbit';   // Gemini auto-transliterates; reuse a clear voice
      case 'en-IN': return 'Zephyr';  // natural Indian-accent female
      default:      return 'Zephyr';
    }
  }

  void _toggleListen() async {
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
    } else {
      final ok = await _speech.initialize();
      if (!ok) return;
      setState(() => _listening = true);
      await _speech.listen(
        localeId: _selectedLang,
        onResult: (r) {
          if (r.finalResult && r.recognizedWords.isNotEmpty) {
            _speech.stop();
            setState(() => _listening = false);
            _ctrl.text = r.recognizedWords;
            _send(r.recognizedWords);
          }
        },
      );
    }
  }

  @override
  void dispose() {
    _audioPlayer.dispose();
    _tts.stop();
    _speech.stop();
    _typingCtrl.dispose();
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _addWelcome() {
    _messages.add(_AskOMessage(
      text: tr('🌾 Hello! I\'m **CropO**, your personal farm AI.\n\n'
          'I\'ve connected to your field **${widget.field.name}** and '
          'I\'m loading your soil, weather & alerts data now...\n\n'
          'Ask me anything about your farm! 🚜'),
      isUser: false,
      timestamp: DateTime.now(),
    ));
  }

  Future<void> _loadContext() async {
    final plot  = widget.field.plotNameForAnalysis;
    final field = widget.field;

    // ── Run all APIs in parallel for speed ──────────────────────────────
    await Future.wait([
      // 1. Soil NPK
      SoilParamApi.fetchNpk(
        plotName: plot,
        plantationDate: field.plantationDate,
      ).timeout(const Duration(seconds: 20)).then((npk) {
        final nStatus = npk.soilN < 30 ? 'CRITICALLY LOW' : npk.soilN < 60 ? 'LOW' : npk.soilN < 120 ? 'ADEQUATE' : 'HIGH';
        final pStatus = npk.soilP < 10 ? 'CRITICALLY LOW' : npk.soilP < 25 ? 'LOW' : npk.soilP < 50 ? 'ADEQUATE' : 'HIGH';
        final kStatus = npk.soilK < 80 ? 'CRITICALLY LOW' : npk.soilK < 150 ? 'LOW' : npk.soilK < 280 ? 'ADEQUATE' : 'HIGH';
        final gndviStatus = npk.gndvi < 0.2 ? 'POOR' : npk.gndvi < 0.4 ? 'MODERATE' : npk.gndvi < 0.6 ? 'GOOD' : 'EXCELLENT';
        final nTrend = npk.nitrogenTrend.length >= 2 ? (npk.nitrogenTrend.last > npk.nitrogenTrend.first ? '↑ improving' : '↓ declining') : '';
        final pTrend = npk.phosphorusTrend.length >= 2 ? (npk.phosphorusTrend.last > npk.phosphorusTrend.first ? '↑ improving' : '↓ declining') : '';
        final kTrend = npk.potassiumTrend.length >= 2 ? (npk.potassiumTrend.last > npk.potassiumTrend.first ? '↑ improving' : '↓ declining') : '';
        _soilSummary =
            'SOIL NUTRITION ANALYSIS:\n'
            '  • Nitrogen (N): ${npk.soilN.toStringAsFixed(1)} mg/kg — $nStatus $nTrend\n'
            '  • Phosphorus (P): ${npk.soilP.toStringAsFixed(1)} mg/kg — $pStatus $pTrend\n'
            '  • Potassium (K): ${npk.soilK.toStringAsFixed(1)} mg/kg — $kStatus $kTrend\n'
            '  • GNDVI Vegetation Index: ${npk.gndvi.toStringAsFixed(3)} — $gndviStatus\n'
            '  • Days since plantation: ${npk.daysSincePlantation}';
      }).catchError((_) { _soilSummary = 'Soil NPK: data unavailable'; }),

      // 2. Water balance / water uptake
      WaterBalanceApi.fetch(field)
          .timeout(const Duration(seconds: 20)).then((w) {
        final waterPct = w.totalWaterVolumeM3 > 0
            ? (w.totalWaterRemainM3 / w.totalWaterVolumeM3 * 100).clamp(0.0, 100.0)
            : 0.0;
        final waterStatus = waterPct > 60 ? 'ADEQUATE' : waterPct > 30 ? 'LOW' : 'CRITICALLY LOW';
        final latestNdmi = w.timeSeries.isNotEmpty ? w.timeSeries.last.ndmi : null;
        final ndmiStatus = latestNdmi == null ? '' : latestNdmi > 0.3 ? 'WELL HYDRATED'
            : latestNdmi > 0.1 ? 'MODERATE STRESS' : 'SEVERE WATER STRESS';
        _waterSummary =
            'WATER UPTAKE ANALYSIS:\n'
            '  • Total water volume in field: ${w.totalWaterVolumeLiters.toStringAsFixed(0)} L (${w.totalWaterVolumeM3.toStringAsFixed(2)} m³)\n'
            '  • Water lost to ETo: ${w.totalEtoLossLiters.toStringAsFixed(0)} L\n'
            '  • Remaining water: ${w.totalWaterRemainLiters.toStringAsFixed(0)} L — ${waterPct.toStringAsFixed(0)}% remaining — $waterStatus\n'
            '  • Latest NDMI index: ${latestNdmi?.toStringAsFixed(3) ?? "--"} — $ndmiStatus\n'
            '  • Field area: ${w.areaM2.toStringAsFixed(0)} m²';
      }).catchError((_) { _waterSummary = 'Water uptake: data unavailable'; }),

      // 3. ET (Evapotranspiration) today
      EtComputeApi.fetch(plot)
          .timeout(const Duration(seconds: 20)).then((et) {
        final etVal = et.etMmPerDay ?? 0.0;
        final etStatus = etVal > 6 ? 'HIGH — irrigate today' : etVal > 4 ? 'MODERATE — monitor soil' : 'LOW — minimal water demand';
        _etSummary =
            'EVAPOTRANSPIRATION (ET) ANALYSIS:\n'
            '  • ET today: ${etVal.toStringAsFixed(2)} mm/day — $etStatus\n'
            '  • Meaning: crop needs ${(etVal * (et.hourly.isNotEmpty ? et.hourly.length : 1)).toStringAsFixed(1)}L/m² to replace today\'s loss';
      }).catchError((_) { _etSummary = 'ET: data unavailable'; }),

      // 4. NDVI growth layer
      PlotLayerApi.fetchGrowth(plot)
          .timeout(const Duration(seconds: 20)).then((ndvi) {
        final score = ndvi.growthScore;
        final ndviRating = score == null ? 'UNKNOWN'
            : score >= 0.6 ? 'EXCELLENT' : score >= 0.4 ? 'GOOD'
            : score >= 0.2 ? 'MODERATE — needs attention' : 'POOR — critical stress';
        _ndviSummary =
            'CROP GROWTH (NDVI) ANALYSIS:\n'
            '  • NDVI score: ${score?.toStringAsFixed(3) ?? "--"} — $ndviRating\n'
            '  • Healthy pixels: ${ndvi.healthyPixelPct?.toStringAsFixed(1) ?? "--"}%\n'
            '  • Moderate stress pixels: ${ndvi.moderatePixelPct?.toStringAsFixed(1) ?? "--"}%\n'
            '  • Weak/severe stress pixels: ${ndvi.weakPixelPct?.toStringAsFixed(1) ?? "--"}%\n'
            '  • Analysis date: ${ndvi.latestImageDate ?? ndvi.analysisEndDate ?? "recent"}';
      }).catchError((_) { _ndviSummary = 'NDVI: data unavailable'; }),

      // 5. Soil moisture
      SoilMoistureApi.fetch(plot)
          .timeout(const Duration(seconds: 20)).then((sm) {
        final latestMoisture = sm.stack.isNotEmpty
              ? sm.stack.last.soilMoisture
              : sm.avgMoisture;
          final smStatus = latestMoisture > 70 ? 'OVERSATURATED — risk of root rot, check drainage'
              : latestMoisture > 60 ? 'WET — no irrigation needed'
              : latestMoisture > 40 ? 'ADEQUATE — monitor in 2 days'
              : latestMoisture > 25 ? 'DRY — irrigate within 24 hours'
              : 'CRITICALLY DRY — irrigate immediately';
          _soilMoistureSummary =
            'SOIL MOISTURE ANALYSIS:\n'
            '  • Current moisture: ${latestMoisture.toStringAsFixed(1)}% — $smStatus\n'
            '  • 30-day average: ${sm.avgMoisture.toStringAsFixed(1)}%\n'
            '  • Data points: ${sm.stack.length} days recorded';
      }).catchError((_) { _soilMoistureSummary = 'Soil moisture: data unavailable'; }),
    ]);

    if (!mounted) return;
    setState(() => _contextLoaded = true);

    // Count how many APIs returned real data
    final loaded = [_soilSummary, _waterSummary, _etSummary, _ndviSummary, _soilMoistureSummary]
        .where((s) => !s.contains('unavailable')).length;

    _messages.add(_AskOMessage(
      text: tr('✅ Farm data loaded ($loaded/5 APIs)! I now have:\n'
          '• 🌿 Soil NPK (Nitrogen, Phosphorus, Potassium)\n'
          '• 💧 Water uptake & NDMI\n'
          '• 🌡️ ET (Evapotranspiration) today\n'
          '• 📊 NDVI crop growth index\n'
          '• 💦 Soil moisture status\n'
          '• 🌤️ Current weather\n'
          '• ⚠️ Active alerts (${widget.alerts.length})\n\n'
          'Ask me anything about your farm!'),
      isUser: false,
      timestamp: DateTime.now(),
    ));
    _scrollToBottom();
  }

  String _buildContext() {
    final w = widget.weather;
    final f = widget.field;

    final weatherStr = w != null
        ? 'Weather: ${w.tempC.toStringAsFixed(1)}°C, '
          '${w.description}, humidity ${w.humidity}%, '
          'wind ${w.windSpeedMs.toStringAsFixed(1)} m/s, '
          'rain ${(w.rainMmLastHour ?? 0).toStringAsFixed(1)} mm/hr'
        : 'Weather: not available';

    final alertsStr = widget.alerts.isEmpty
        ? 'No active alerts'
        : widget.alerts.take(5).map((a) =>
            '- [${a.severity.toUpperCase()}] ${a.type}: ${a.title}').join('\n');

    return '''
FARM CONTEXT for "${f.name}":
- Crop: ${f.crop}${f.cropVariety != null ? ' (${f.cropVariety})' : ''}
- Stage: ${f.stage}
- Area: ${f.area}
- Plantation date: ${f.plantationDate ?? 'unknown'}
- Location: lat ${f.center[0].toStringAsFixed(4)}, lon ${f.center[1].toStringAsFixed(4)}
- $weatherStr
- $_soilSummary
- $_waterSummary
- $_etSummary
- $_ndviSummary
- $_soilMoistureSummary
- Active alerts:
$alertsStr

INSTRUCTIONS FOR THIS FARM:
Based on the above real data, give specific actionable advice.
Reference exact values (e.g., "Your nitrogen is 42 mg/kg which is low — apply urea at 2 bags/acre").
Do NOT give generic advice — always connect to the actual numbers from the farm data.
''';
  }

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        margin: const EdgeInsets.all(16),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF0D1B2A),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 36, height: 4,
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2)),
          ),
          const TX('Attach Image', style: TextStyle(
              color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: GestureDetector(
              onTap: () => Navigator.pop(context, ImageSource.camera),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 16),
                decoration: BoxDecoration(
                  color: _blue.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _blue.withOpacity(0.4))),
                child: const Column(children: [
                  Icon(Icons.camera_alt_rounded, color: _blue, size: 28),
                  SizedBox(height: 6),
                  TX('Camera', style: TextStyle(
                      color: _blue, fontWeight: FontWeight.w700, fontSize: 14)),
                ]),
              ),
            )),
            const SizedBox(width: 12),
            Expanded(child: GestureDetector(
              onTap: () => Navigator.pop(context, ImageSource.gallery),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 16),
                decoration: BoxDecoration(
                  color: _green.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _green.withOpacity(0.4))),
                child: const Column(children: [
                  Icon(Icons.photo_library_rounded, color: _green, size: 28),
                  SizedBox(height: 6),
                  TX('Gallery', style: TextStyle(
                      color: _green, fontWeight: FontWeight.w700, fontSize: 14)),
                ]),
              ),
            )),
          ]),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (source == null) return;
    final picked = await picker.pickImage(
        source: source, maxWidth: 1280, maxHeight: 1280, imageQuality: 85);
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    if (!mounted) return;
    setState(() {
      _attachedImage = bytes;
      _attachedImageName = picked.name;
    });
  }

  /// Readable name of the app's currently selected UI language, for the
  /// Gemini prompt's language instruction (see _send()).
  String _appLanguageName() {
    switch (appLocale.value.languageCode) {
      case 'hi': return 'Hindi';
      case 'mr': return 'Marathi';
      case 'kn': return 'Kannada';
      case 'ta': return 'Tamil';
      default:   return 'English';
    }
  }

  /// Detect language from text and auto-set TTS if different
  String _detectLang(String text) {
    // Devanagari (Hindi/Marathi)
    if (RegExp(r'[\u0900-\u097F]').hasMatch(text)) {
      // Marathi-specific words
      if (RegExp(r'(आहे|मला|आपण|शेत|पाऊस|माती)').hasMatch(text)) return 'mr-IN';
      return 'hi-IN';
    }
    // Kannada
    if (RegExp(r'[\u0C80-\u0CFF]').hasMatch(text)) return 'kn-IN';
    // Tamil
    if (RegExp(r'[\u0B80-\u0BFF]').hasMatch(text)) return 'ta-IN';
    return 'en-IN';
  }

  Future<void> _send(String text) async {
    final img = _attachedImage;
    final hasImg = img != null;
    if (text.trim().isEmpty && !hasImg) return;
    _ctrl.clear();
    // Auto-detect language from user input
    if (text.trim().isNotEmpty) _autoDetectAndSetLang(text.trim());
    setState(() {
      _messages.add(_AskOMessage(
          text: text.trim().isEmpty && hasImg ? '📸 Image attached' : text.trim(),
          isUser: true,
          imageBytes: img,
          timestamp: DateTime.now()));
      _attachedImage = null;
      _attachedImageName = null;
      _loading = true;
    });
    _scrollToBottom();
    DiaryService.log(
      category: DiaryCategory.chat,
      title: 'Asked CropO a question',
      detail: text.trim().isEmpty && hasImg ? '📸 Sent an image' : text.trim(),
    );

    try {
      // Image attachments MUST stay on the Gemini path — the new CropO
      // Chatbot Backend's request format (plot_id/message/history/
      // language/session_id) has no field for image data at all, and its
      // whole design is server-side context lookup by plot_id, not an
      // uploaded image. Text-only messages go through the new backend,
      // now that it's confirmed working (this was tried once before and
      // rolled back — see the historical note kept on _sendViaBackend
      // below — this re-enables it for the text path specifically).
      if (!hasImg) {
        await _sendViaBackend(text);
        return;
      }
      final apiKey = AppEnv.geminiApiKey;
      if (apiKey.isEmpty) {
        _addBot('⚠️ Gemini API key not configured. Please add GEMINI_API_KEY to your .env file.');
        return;
      }

      // Authoritative crop-specific micronutrient schedule (148-crop
      // agronomy database) — grounds Gemini's fertilizer advice in real
      // dosage/timing data instead of relying purely on its own training
      // knowledge. Empty string if this crop isn't in the dataset; Gemini
      // is instructed to fall back to its general knowledge in that case.
      final scheduleContext = await FertilizerScheduleService
          .buildPromptContext(widget.field.crop);

      final url = AppEnv.geminiGenerateContentUrl(model: 'gemini-2.5-flash');

      final List<Map<String, dynamic>> parts = [];

      final prompt = '''
You are CropO, an expert farm AI assistant in the CropO app. You help farmers with crops, weather, soil, pests, and navigating the app.

APP FEATURE GUIDE (answer navigation questions accurately):
- Dashboard: Main screen with map, weather animation, Live badge top-left, field boundary overlay, FAB menu (hamburger bottom-left)
- AI HELP cluster (open FAB → AI HELP): AI SCAN (scan plant disease), MEASURE (measure field area), AI CAM (count fruits/yield)
- FARM BOARD cluster (open FAB → FARM BOARD): INSIGHTS (soil nutrients, pest, irrigation, weather cards), SOIL (soil health map), MARKET (mandi prices, storage)
- FARM STATUS cluster (open FAB → FARM STATUS): NDVI (crop growth layer), NDWI (water uptake layer), tap circles to filter zones
- Top-right AA button: Profile, streak, today's plan, logout
- Bottom bar: 💧 irrigation %, CropO GIF (back to main screen), 🌿 field score, Assist button (opens this chat)
- Weather badge (Live, top area): shows real-time weather animation on map

RAIN PREDICTION from image:
- Dark grey heavy clouds → high rain probability (>70%)
- Light grey scattered clouds → moderate chance (30-60%)
- White fluffy cumulus → low chance (<20%)
- Clear blue sky → very low (<5%)
- Orange/red sunset clouds → possible next 12-18 hours

RULES:
- CRITICAL: The farmer's app is currently set to "${_appLanguageName()}" — respond in this language by default, including for short taps on preset suggestion buttons (which are always shown in English regardless of app language, so their English text is NOT a signal to answer in English). If the user's typed message is clearly written in a different supported language (English, Hindi/Devanagari, Marathi, Kannada, or Tamil) than the app's current setting, respect that and answer in the language they actually typed in instead — that's a deliberate signal they want to switch for this message. Never mix languages within one answer.
- ALWAYS use the exact farm data values from the Farm context below — NEVER give generic advice
- Reference specific numbers e.g. "Your Nitrogen is 42 mg/kg (low for coffee) → apply urea at 2 bags/acre"

RESPONSE STYLE:
- Never restrict your answer to a fixed number of lines. Answer as thoroughly as the question deserves.
- For farming questions: explain the full reasoning — the "why" behind each recommendation, what the data means, what will happen if the farmer acts (or doesn't), and any relevant caveats. Do not compress or summarise when detailed reasoning is more useful.
- Use clear sections or bullet points to organise long answers, but never cut your reasoning short just to keep the response brief.
- Pure navigation questions (where is X button, how do I open Y screen): these can be concise — a step-by-step list is enough.
- Everything else — soil, pests, irrigation, weather, growth, market, general advice — go deep. A longer, complete answer is always better than a short one that leaves the farmer guessing.

FERTILIZER RECOMMENDATIONS — COMPULSORY, NOT OPTIONAL:
For EVERY farming/crop/soil/plant-related question — not just when the user explicitly asks about fertilizer — you MUST end your answer with a fertilizer recommendation section. This applies even if the user's question was about something else (pests, irrigation, weather, growth, general crop health) — tie the fertilizer advice back to what's relevant for their crop and current data. Do NOT skip this section.
The ONLY exception: pure app-navigation questions ("where is the X button", "how do I open Y screen") — those get no fertilizer section.

${scheduleContext.isNotEmpty ? '''
A REFERENCE DATA block for this exact crop is provided below (CropO's own
agronomy database — sourced from ICAR/IARI/FAO/IPNI-derived guidance). This
is authoritative: when it covers the current growth stage, base your
chemical dose, source, method, and timing on it rather than inventing
numbers. Still use your own knowledge to: pick which stage is most relevant
right now (compare the plantation date to each stage's DAS/DAT window),
explain the reasoning in plain language, connect it to this farm's actual
soil/NDVI/weather data, and answer anything the reference data doesn't
cover. Never just recite the table — synthesize it into real advice.
''' : '''
This crop is not in CropO's structured agronomy database, so give a
sensible general-maintenance recommendation from your own knowledge —
appropriate for the crop and growth stage, still following the
chemical + organic format below.
'''}

Always give the farmer BOTH options, never just one path:
🧪 Chemical option — the exact product and quantity (e.g. "Apply DAP at 50kg/acre" or "Top-dress with Urea 25kg/acre, split into 2 doses").
🌿 Organic option — a real alternative achieving a similar effect (e.g. "Or use well-rotted FYM/compost at 2-3 tonnes/acre", "vermicompost 1-1.5 tonnes/acre for N", "rock phosphate or bone meal for P", "wood ash or potash-rich compost for K", "neem cake for slow-release N + pest suppression", "Jeevamrut/Panchagavya as a foliar organic booster").
Briefly note the trade-off where relevant (organic = slower release, improves soil health long-term; chemical = faster correction, no soil-health side benefit). Let the farmer choose — don't push one over the other unless their data clearly demands urgency (severe deficiency → lean chemical for speed, mild deficiency → organic is enough).
If you don't have a specific nutrient deficiency value for this crop, still give a sensible general-maintenance fertilizer recommendation (both chemical and organic) appropriate for the crop and growth stage — never omit this section just because exact NPK numbers aren't available.
${scheduleContext.isNotEmpty ? '\n$scheduleContext' : ''}

FOR "Farm Status", "How is my farm", "Full report", "Analyze my farm" questions:
Write a DETAILED MULTI-PARAGRAPH REPORT with these sections, using ALL data available:

🌿 SOIL NUTRITION REPORT
Write 2-3 sentences analyzing each nutrient (N, P, K) with its actual value, what it means for this specific crop at this growth stage, trend direction, and BOTH a chemical fertilizer recommendation (exact product + quantity, e.g. "Apply DAP at 50kg/acre" or "Top-dress with MOP 25kg/acre") AND an organic alternative (e.g. "or compost/FYM 2-3 tonnes/acre", "vermicompost for N", "rock phosphate for P", "wood ash for K").

💧 WATER & IRRIGATION REPORT  
Write 2-3 sentences covering soil moisture status, ET rate, water remaining, NDMI index, whether farmer should irrigate today, and how much water to apply if yes.

🌱 CROP GROWTH REPORT
Write 2-3 sentences on NDVI score, percentage of field showing healthy vs stressed growth, what the stressed zones indicate, and what action to take in those zones.

☁️ WEATHER IMPACT REPORT
Write 1-2 sentences on how today's temperature, humidity, rain, and wind are affecting the crop and whether conditions are suitable for field work or spraying.

⚠️ PRIORITY ACTION PLAN
List the top 3-5 actions the farmer must take this week, ranked by urgency with specific products, quantities, and timing.

📊 OVERALL FARM HEALTH SCORE
Give an overall score out of 100 with a 1-sentence summary of farm health.

- Never say "Great question!" or repeat the question
- Always finish every sentence completely
- Always use the actual numbers from the data — never say "check with expert" when you have the data

FOLLOW-UP SUGGESTIONS — MANDATORY LAST LINE:
After your full answer, on its own final line, output exactly one line starting with
"FOLLOWUPS:" followed by 4 short natural follow-up questions the farmer might want to
ask next, separated by " | ". Each suggestion must be directly relevant to the question
just answered and this farm's data — not generic. Keep each under 8 words, no numbering,
no quotes. Example: FOLLOWUPS: Nutrient schedule for this crop | Signs of deficiency | How to boost yield? | Best pesticide to use
This line must always be present, in the same language as your answer, and must be the
very last line with nothing after it.

Farm context: ${_buildContext()}

${text.trim().isNotEmpty ? text.trim() : 'Analyze this image. If it shows sky/clouds, predict rain chance with reasoning. Otherwise give key farming observation.'}
''';

      parts.add({'text': prompt});

      if (hasImg) {
        final b64 = base64Encode(img);
        parts.add({
          'inline_data': {
            'mime_type': 'image/jpeg',
            'data': b64,
          }
        });
      }

      final resp = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [
            {'parts': parts}
          ],
          'generationConfig': {
            'temperature': 0.3,
            'maxOutputTokens': 8192,
          },
        }),
      ).timeout(const Duration(seconds: 60));

      if (resp.statusCode == 200) {
        final j = jsonDecode(resp.body) as Map<String, dynamic>;
        final candidates = j['candidates'] as List?;
        final rawReply = candidates != null && candidates.isNotEmpty
            ? (candidates.first['content']['parts'] as List).first['text'] as String
            : 'Sorry, no response received.';
        final (cleanReply, followUps) = _extractFollowUps(rawReply);
        if (followUps.isNotEmpty && mounted) {
          setState(() => _followUps = followUps);
        }
        _addBot(cleanReply);
      } else {
        _addBot('⚠️ Gemini error (${resp.statusCode}). Please try again.');
      }
    } catch (e) {
      _addBot('⚠️ Connection error. Please check internet and try again.');
    }
  }

  /// Calls the new CropO Chatbot Backend (FastAPI + Redis pre-fetched
  /// context, SSE token streaming). Unlike the Gemini path above, this
  /// backend builds its own context server-side (soil/weather/crop data
  /// keyed by plot_id) rather than the app sending an elaborate prompt —
  /// so the follow-up-suggestions format, response style, and fertilizer-
  /// recommendation rules the old prompt enforced are now whatever this
  /// backend implements server-side. Worth confirming those still match
  /// once this is actually tested against the real backend, rather than
  /// assuming parity.
  ///
  /// Accumulates the full SSE stream before displaying anything (no
  /// progressive "typing" effect yet) — the simpler, lower-risk way to
  /// wire this in for a first pass; a token-by-token typing UI can be
  /// layered on later once the basic integration is confirmed working.
  Future<void> _sendViaBackend(String text) async {
    try {
      final url = '${AppEnv.chatbotBackendUrl}/chat';
      final history = _messages
          .where((m) => m.imageBytes == null) // backend has no image support to give history context about
          .map((m) => {'role': m.isUser ? 'user' : 'assistant', 'content': m.text})
          .toList();
      // Drop the message we just added locally — it's sent separately
      // as `message`, not as part of `history`.
      if (history.isNotEmpty) history.removeLast();

      final langCode = _selectedLang.split('-').first; // 'en-IN' -> 'en'

      final request = http.Request('POST', Uri.parse(url));
      request.headers['Content-Type'] = 'application/json';
      request.headers['Accept'] = 'text/event-stream';
      request.body = jsonEncode({
        'plot_id': widget.field.id,
        'message': text.isNotEmpty ? text : 'Analyze my farm',
        'history': history,
        'language': langCode,
        'session_id': _sessionId,
        'response_mode': 'normal',
      });

      final streamed = await request.send().timeout(const Duration(seconds: 60));

      if (streamed.statusCode != 200) {
        _addBot('⚠️ Chatbot backend error (${streamed.statusCode}). Please try again.');
        return;
      }

      final buffer = StringBuffer();
      await for (final chunk in streamed.stream.transform(utf8.decoder)) {
        for (final rawLine in chunk.split('\n')) {
          final line = rawLine.trim();
          if (line.isEmpty || !line.startsWith('data:')) continue;
          final payload = line.substring(5).trim();
          if (payload.isEmpty || payload == '[DONE]') continue;
          // Try common SSE token field names; fall back to raw text if
          // the payload isn't JSON or doesn't match a known shape — the
          // exact format isn't confirmed against the real backend yet.
          try {
            final decoded = jsonDecode(payload);
            if (decoded is Map) {
              final token = decoded['token'] ?? decoded['text'] ??
                  decoded['content'] ?? decoded['delta'];
              if (token != null) { buffer.write(token.toString()); continue; }
            }
            buffer.write(payload);
          } catch (_) {
            buffer.write(payload);
          }
        }
      }

      final fullReply = buffer.toString();
      if (fullReply.trim().isEmpty) {
        _addBot('⚠️ No response received. Please try again.');
        return;
      }
      final (cleanReply, followUps) = _extractFollowUps(fullReply);
      if (followUps.isNotEmpty && mounted) {
        setState(() => _followUps = followUps);
      }
      _addBot(cleanReply);
    } catch (e) {
      _addBot('⚠️ Connection error. Please check internet and try again.');
    }
  }

  /// Splits the trailing "FOLLOWUPS: a | b | c | d" line off a Gemini
  /// reply, returning the cleaned answer text and the parsed suggestions
  /// (empty list if the model didn't include the line for some reason).
  (String, List<String>) _extractFollowUps(String raw) {
    final lines = raw.trimRight().split('\n');
    for (int i = lines.length - 1; i >= 0 && i >= lines.length - 3; i--) {
      final line = lines[i].trim();
      if (line.toUpperCase().startsWith('FOLLOWUPS:')) {
        final rest = line.substring(line.indexOf(':') + 1).trim();
        final qs = rest.split('|').map((s) => s.trim())
            .where((s) => s.isNotEmpty).take(4).toList();
        final cleaned = lines.sublist(0, i).join('\n').trimRight();
        return (cleaned.isEmpty ? raw : cleaned, qs);
      }
    }
    return (raw, const []);
  }

  void _addBot(String text) {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _messages.add(_AskOMessage(
          text: text, isUser: false, timestamp: DateTime.now()));
    });
    _scrollToBottom();
  }

  void _autoDetectAndSetLang(String userInput) {
    // Only auto-switch TTS voice if user types in a non-Latin script
    // Do NOT switch for English input — keep user's manually selected language
    final detected = _detectLang(userInput);
    final isNonLatin = detected != 'en-IN';
    if (isNonLatin && detected != _selectedLang) {
      _setLanguage(detected);
    }
    // English text never triggers auto-switch — user's panel selection is respected
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.of(context).size.height;
    final keyboardH = MediaQuery.of(context).viewInsets.bottom;
    // Keep the sheet at a comfortable share of the screen when the
    // keyboard is hidden, but grow it to also cover the keyboard once
    // it opens so the input bar sits just above the keys instead of
    // being squeezed/covered by them.
    final sheetHeight = (h * 0.88) + keyboardH;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      height: sheetHeight > h ? h : sheetHeight,
      decoration: const BoxDecoration(
        color: _bgLight,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboardH),
        child: Column(children: [
        // ── Drag handle ────────────────────────────────────────────
        Center(
          child: Container(
            margin: const EdgeInsets.only(top: 10, bottom: 4),
            width: 40, height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2)),
          ),
        ),

        // ── Header ─────────────────────────────────────────────────
        Container(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [_bgDark, Color(0xFF1A3A5C)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: _blue.withOpacity(0.3),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(children: [
            // GIF avatar
            Container(
              width: 46, height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white.withOpacity(0.3), width: 2),
              ),
              child: ClipOval(
                child: Image.asset(
                  'assets/images/asko_chatbot.gif',
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const TX('CropO',
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 18,
                        letterSpacing: 0.5)),
                Text(
                  '${tr('Farm AI • ')}${widget.field.name}',
                  style: TextStyle(
                      color: Colors.white.withOpacity(0.65),
                      fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ]),
            ),
            // Status badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _green.withOpacity(0.25),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _green.withOpacity(0.5)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 6, height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _contextLoaded
                        ? const Color(0xFF69F0AE)
                        : Colors.orange,
                  ),
                ),
                const SizedBox(width: 5),
                TX(
                  _contextLoaded ? 'Ready' : 'Loading...',
                  style: TextStyle(
                      color: _contextLoaded
                          ? const Color(0xFF69F0AE)
                          : Colors.orange,
                      fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ]),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => Navigator.of(context).pop(),
              child: Container(
                width: 32, height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withOpacity(0.12),
                ),
                child: const Icon(Icons.close_rounded,
                    color: Colors.white, size: 16),
              ),
            ),
          ]),
        ),

        // ── Language selector row ────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: Row(children: [
            const Icon(Icons.language_rounded, size: 14, color: Colors.grey),
            const SizedBox(width: 6),
            ..._languages.entries.map((e) {
              final selected = _selectedLang == e.value;
              return GestureDetector(
                onTap: () => _setLanguage(e.value),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: selected ? _blue : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected ? _blue : Colors.grey.shade300,
                      width: 1.5,
                    ),
                  ),
                  child: TX(e.key,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: selected ? Colors.white : Colors.grey.shade600)),
                ),
              );
            }),
            const Spacer(),
            // Mic live indicator
            if (_listening)
              Row(children: [
                Container(width: 8, height: 8,
                    decoration: const BoxDecoration(
                        shape: BoxShape.circle, color: Colors.red)),
                const SizedBox(width: 4),
                const TX('Listening…', style: TextStyle(fontSize: 12, color: Colors.red, fontWeight: FontWeight.w700)),
              ]),
          ]),
        ),

        // ── Messages ───────────────────────────────────────────────
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            itemCount: _messages.length + 1,
            itemBuilder: (_, i) {
              if (i == _messages.length) {
                return _loading
                    ? _TypingBubble(ctrl: _typingCtrl)
                    : _SuggestionCard(
                        title: _followUps.isEmpty
                            ? 'Try asking something like:'
                            : 'You might also want to know:',
                        items: _followUps.isEmpty
                            ? _quickPrompts.map((p) => '${p.$1} ${p.$2}').toList()
                            : _followUps,
                        onTap: _send,
                      );
              }
              final m = _messages[i];
              return _MessageBubble(
                msg: m,
                onSpeak: m.isUser ? null : () => _speak(m.text, m.id),
                isSpeaking: _ttsPlaying && _speakingMsgId == m.id,
              );
            },
          ),
        ),

        // ── Attached image preview ────────────────────────────────
        if (_attachedImage != null)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Stack(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.memory(
                  _attachedImage!,
                  height: 90,
                  width: 90,
                  fit: BoxFit.cover,
                ),
              ),
              Positioned(
                top: 4, right: 4,
                child: GestureDetector(
                  onTap: () => setState(() { _attachedImage = null; _attachedImageName = null; }),
                  child: Container(
                    width: 22, height: 22,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black87),
                    child: const Icon(Icons.close, color: Colors.white, size: 13),
                  ),
                ),
              ),
            ]),
          ),

        // ── Input bar ──────────────────────────────────────────────
        Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(26),
            boxShadow: [
              BoxShadow(
                  color: _blue.withOpacity(0.12),
                  blurRadius: 16,
                  offset: const Offset(0, 3)),
            ],
            border: Border.all(color: _blue.withOpacity(0.2), width: 1.2),
          ),
          child: Row(children: [
            // ── Attach image button (WhatsApp-style) ─────────────
            GestureDetector(
              onTap: _pickImage,
              child: Container(
                width: 40, height: 40,
                margin: const EdgeInsets.only(left: 6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _attachedImage != null
                      ? _green.withOpacity(0.15)
                      : Colors.grey.shade100,
                  border: Border.all(
                      color: _attachedImage != null
                          ? _green.withOpacity(0.5)
                          : Colors.grey.shade300,
                      width: 1),
                ),
                child: Icon(
                  Icons.attach_file_rounded,
                  color: _attachedImage != null ? _green : Colors.grey.shade500,
                  size: 18,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                controller: _ctrl,
                maxLines: 3,
                minLines: 1,
                style: const TextStyle(
                    fontSize: 15, color: Color(0xFF1A1A2E)),
                decoration: InputDecoration(
                  hintText: _attachedImage != null
                      ? 'Add a message (optional)…'
                      : 'Ask about your farm…',
                  hintStyle: TextStyle(
                      color: Colors.grey.shade400, fontSize: 14),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(vertical: 14),
                ),
                onSubmitted: _send,
                textInputAction: TextInputAction.send,
              ),
            ),
            // ── Mic button ─────────────────────────────────────
            GestureDetector(
              onTap: _toggleListen,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 38, height: 38,
                margin: const EdgeInsets.only(right: 4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _listening
                      ? Colors.red.withOpacity(0.15)
                      : Colors.grey.shade100,
                  border: Border.all(
                      color: _listening ? Colors.red : Colors.grey.shade300,
                      width: 1.5),
                ),
                child: Icon(
                  _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                  color: _listening ? Colors.red : Colors.grey.shade500,
                  size: 18,
                ),
              ),
            ),
            // ── Send button ─────────────────────────────────────
            GestureDetector(
              onTap: () => _send(_ctrl.text),
              child: Container(
                width: 42, height: 42,
                margin: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: _attachedImage != null
                        ? [_green, const Color(0xFF1B5E20)]
                        : [_blue, _green],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  boxShadow: [
                    BoxShadow(
                        color: _blue.withOpacity(0.35),
                        blurRadius: 8,
                        offset: const Offset(0, 3)),
                  ],
                ),
                child: const Icon(Icons.send_rounded, color: Colors.white, size: 18),
              ),
            ),
          ]),
        ),
      ]),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
//  SUGGESTION CARD — vertical list of preset / follow-up questions,
//  shown as the last item in the conversation. Defaults appear right
//  after the welcome message; once an answer comes back, this swaps to
//  contextual follow-ups relevant to that answer.
// ─────────────────────────────────────────────────────────────────────────
class _SuggestionCard extends StatelessWidget {
  final String title;
  final List<String> items;
  final ValueChanged<String> onTap;
  const _SuggestionCard({
    required this.title,
    required this.items,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 12, left: 4, right: 40),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEFFAF0),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFBBE5C0), width: 1.2),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TX(title,
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF1B5E20))),
        const SizedBox(height: 10),
        for (final q in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GestureDetector(
              onTap: () => onTap(q),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFD7EFDA)),
                ),
                child: Row(children: [
                  Container(
                    width: 20, height: 20,
                    decoration: const BoxDecoration(color: Color(0xFF2E7D32), shape: BoxShape.circle),
                    child: const Icon(Icons.arrow_forward_rounded, size: 12, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: TX(q,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF1B4332)))),
                  const Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF2E7D32)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
//  MESSAGE BUBBLE
// ─────────────────────────────────────────────────────────────────────────
class _MessageBubble extends StatelessWidget {
  final _AskOMessage msg;
  final VoidCallback? onSpeak;
  final bool isSpeaking;
  const _MessageBubble({required this.msg, this.onSpeak, this.isSpeaking = false});

  // Parse **bold** markdown
  List<TextSpan> _parseText(String text, Color baseColor) {
    final spans = <TextSpan>[];
    final regex = RegExp(r'\*\*(.+?)\*\*');
    int last = 0;
    for (final m in regex.allMatches(text)) {
      if (m.start > last) {
        spans.add(TextSpan(
            text: text.substring(last, m.start),
            style: TextStyle(color: baseColor)));
      }
      spans.add(TextSpan(
          text: m.group(1),
          style: TextStyle(
              color: baseColor,
              fontWeight: FontWeight.w800)));
      last = m.end;
    }
    if (last < text.length) {
      spans.add(TextSpan(
          text: text.substring(last),
          style: TextStyle(color: baseColor)));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final isUser = msg.isUser;
    const userColor = Color(0xFF1565C0);
    const botTextColor = Color(0xFF1A2A3A);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            Container(
              width: 32, height: 32,
              decoration: const BoxDecoration(shape: BoxShape.circle),
              child: ClipOval(
                child: Image.asset(
                  'assets/images/asko_chatbot.gif',
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                gradient: isUser
                    ? const LinearGradient(
                        colors: [userColor, Color(0xFF1976D2)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      )
                    : null,
                color: isUser ? null : Colors.white,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18),
                  topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(isUser ? 18 : 4),
                  bottomRight: Radius.circular(isUser ? 4 : 18),
                ),
                boxShadow: [
                  BoxShadow(
                    color: (isUser ? userColor : Colors.black)
                        .withOpacity(0.10),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
                border: isUser
                    ? null
                    : Border.all(
                        color: const Color(0xFF1565C0).withOpacity(0.08),
                        width: 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (msg.imageBytes != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        msg.imageBytes!,
                        width: 180,
                        height: 135,
                        fit: BoxFit.cover,
                      ),
                    ),
                    if (msg.text.isNotEmpty && msg.text != '📸 Image attached')
                      const SizedBox(height: 6),
                  ],
                  if (msg.text.isNotEmpty && msg.text != '📸 Image attached')
                    RichText(
                      text: TextSpan(
                        style: const TextStyle(
                            fontSize: 15, height: 1.55,
                            fontWeight: FontWeight.w500),
                        children: _parseText(
                          msg.text,
                          isUser ? Colors.white : botTextColor,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // ── Speak button for bot messages ──────────────────────
          if (!isUser && onSpeak != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 2),
              child: GestureDetector(
                onTap: onSpeak,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSpeaking
                        ? const Color(0xFF1565C0).withOpacity(0.12)
                        : Colors.grey.shade100,
                    border: Border.all(
                        color: isSpeaking
                            ? const Color(0xFF1565C0).withOpacity(0.4)
                            : Colors.grey.shade300,
                        width: 1),
                  ),
                  child: Icon(
                    isSpeaking ? Icons.stop_rounded : Icons.volume_up_rounded,
                    size: 14,
                    color: isSpeaking
                        ? const Color(0xFF1565C0)
                        : Colors.grey.shade500,
                  ),
                ),
              ),
            ),
          if (isUser) const SizedBox(width: 6),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
//  TYPING INDICATOR
// ─────────────────────────────────────────────────────────────────────────
class _TypingBubble extends StatelessWidget {
  final AnimationController ctrl;
  const _TypingBubble({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Container(
          width: 32, height: 32,
          decoration: const BoxDecoration(shape: BoxShape.circle),
          child: ClipOval(
            child: Image.asset(
              'assets/images/asko_chatbot.gif',
              fit: BoxFit.cover,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomRight: Radius.circular(18),
              bottomLeft: Radius.circular(4),
            ),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.06), blurRadius: 6)
            ],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _AnimDot(ctrl: ctrl, delay: 0.0),
            const SizedBox(width: 5),
            _AnimDot(ctrl: ctrl, delay: 0.3),
            const SizedBox(width: 5),
            _AnimDot(ctrl: ctrl, delay: 0.6),
          ]),
        ),
      ]),
    );
  }
}

class _AnimDot extends StatelessWidget {
  final AnimationController ctrl;
  final double delay;
  const _AnimDot({required this.ctrl, required this.delay});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ctrl,
      builder: (_, __) {
        final t = sin(((ctrl.value - delay) % 1.0) * pi);
        final y = -6.0 * t.clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(0, y),
          child: Container(
            width: 8, height: 8,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [Color(0xFF1565C0), Color(0xFF2E7D32)],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
//  DATA MODEL
// ─────────────────────────────────────────────────────────────────────────
class _AskOMessage {
  final String id;
  final String text;
  final bool isUser;
  final DateTime timestamp;
  final Uint8List? imageBytes;

  _AskOMessage({
    String? id,
    required this.text,
    required this.isUser,
    required this.timestamp,
    this.imageBytes,
  }) : id = id ?? DateTime.now().microsecondsSinceEpoch.toString();
}


// ═══════════════════════════════════════════════════════════════════════════
//  HEALTH METER ANIMATION WIDGET  — centered, big, arc sweep + face
// ═══════════════════════════════════════════════════════════════════════════

class HealthMeterWidget extends StatefulWidget {
  final int healthScore;
  const HealthMeterWidget({super.key, required this.healthScore});

  @override
  State<HealthMeterWidget> createState() => _HealthMeterWidgetState();
}

class _HealthMeterWidgetState extends State<HealthMeterWidget>
    with TickerProviderStateMixin {
  // Arc sweep: 0 → score
  late AnimationController _arcCtrl;
  late Animation<double> _arcAnim;

  // Entry scale pop
  late AnimationController _entryCtrl;
  late Animation<double> _entryAnim;

  // Continuous idle: bounce (happy) or shake (sad)
  late AnimationController _idleCtrl;
  late Animation<double> _idleAnim;

  // Glow pulse
  late AnimationController _glowCtrl;
  late Animation<double> _glowAnim;

  // Face expression fade-in
  late AnimationController _faceCtrl;

  // Blink — periodic quick eye-close, independent of the tier-based idle
  // motion above (this is for the drawn face itself, not the bounce/sway).
  late AnimationController _blinkCtrl;
  late Animation<double> _blinkAnim;

  // Slow breathing scale on the face — subtle, same for every tier.
  late AnimationController _breatheCtrl;
  late Animation<double> _breatheAnim;

  @override
  void initState() {
    super.initState();
    final hs = widget.healthScore;

    // 1. Entry scale — pop in from 0
    _entryCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _entryAnim = CurvedAnimation(parent: _entryCtrl, curve: Curves.elasticOut);

    // 2. Arc sweep — starts after entry, sweeps in circular fashion
    _arcCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600));
    _arcAnim = Tween<double>(begin: 0, end: hs / 100.0).animate(
        CurvedAnimation(parent: _arcCtrl, curve: Curves.easeOutCubic));

    // 3. Face fades in after arc settles
    _faceCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 400));

    // 4. Idle animation — emotion comes from motion now (no emoji overlay).
    //    Each tier has a distinct character:
    //      ≥80  excellent — soft happy bounce (1s, gentle)
    //      ≥60  good      — calm sway          (1.4s, mild)
    //      ≥40  worried   — nervous sway       (260ms, mid amplitude)
    //      <40  critical  — frantic shake      (90ms, high amplitude)
    _idleCtrl = AnimationController(
        vsync: this,
        duration: Duration(milliseconds:
            hs >= 80 ? 1000 :
            hs >= 60 ? 1400 :
            hs >= 40 ? 260  : 90));

    if (hs >= 80) {
      // Excellent — happy bounce
      _idleAnim = Tween<double>(begin: 0, end: -12)
          .animate(CurvedAnimation(parent: _idleCtrl, curve: Curves.easeInOut));
    } else if (hs >= 60) {
      // Good — gentle calm bounce
      _idleAnim = Tween<double>(begin: 0, end: -6)
          .animate(CurvedAnimation(parent: _idleCtrl, curve: Curves.easeInOut));
    } else if (hs >= 40) {
      // Worried — nervous side-to-side sway
      _idleAnim = Tween<double>(begin: -5, end: 5)
          .animate(CurvedAnimation(parent: _idleCtrl, curve: Curves.easeInOut));
    } else {
      // Critical — frantic shake
      _idleAnim = Tween<double>(begin: -8, end: 8)
          .animate(CurvedAnimation(parent: _idleCtrl, curve: Curves.linear));
    }
    _idleCtrl.repeat(reverse: true);

    // 5. Glow pulse
    _glowCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600))
      ..repeat(reverse: true);
    _glowAnim = Tween<double>(begin: 0.3, end: 1.0)
        .animate(CurvedAnimation(parent: _glowCtrl, curve: Curves.easeInOut));

    // 6. Blink — mostly-open eyes with a quick close every few seconds.
    // Uses a single looping controller with a curve shaped so the "closed"
    // moment is a brief dip rather than spending half the cycle shut.
    _blinkCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 3200))
      ..repeat();
    _blinkAnim = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 0.0), weight: 82),
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0)
          .chain(CurveTween(curve: Curves.easeIn)), weight: 6),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0)
          .chain(CurveTween(curve: Curves.easeOut)), weight: 6),
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 0.0), weight: 6),
    ]).animate(_blinkCtrl);

    // 7. Slow breathing scale — same gentle pulse regardless of tier.
    _breatheCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2600))
      ..repeat(reverse: true);
    _breatheAnim = CurvedAnimation(parent: _breatheCtrl, curve: Curves.easeInOut);

    // Sequence: entry → arc → face
    _entryCtrl.forward().then((_) {
      _arcCtrl.forward().then((_) => _faceCtrl.forward());
    });
  }

  @override
  void didUpdateWidget(covariant HealthMeterWidget old) {
    super.didUpdateWidget(old);
    if (old.healthScore == widget.healthScore) return;
    // Score changed — re-bake animations and rebuild so the correct GIF shows.
    _idleCtrl.stop();
    final hs = widget.healthScore;
    _idleCtrl.duration = Duration(milliseconds:
        hs >= 80 ? 1000 : hs >= 60 ? 1400 : hs >= 40 ? 260 : 90);
    if (hs >= 80) {
      _idleAnim = Tween<double>(begin: 0, end: -12)
          .animate(CurvedAnimation(parent: _idleCtrl, curve: Curves.easeInOut));
    } else if (hs >= 60) {
      _idleAnim = Tween<double>(begin: 0, end: -6)
          .animate(CurvedAnimation(parent: _idleCtrl, curve: Curves.easeInOut));
    } else if (hs >= 40) {
      _idleAnim = Tween<double>(begin: -5, end: 5)
          .animate(CurvedAnimation(parent: _idleCtrl, curve: Curves.easeInOut));
    } else {
      _idleAnim = Tween<double>(begin: -8, end: 8)
          .animate(CurvedAnimation(parent: _idleCtrl, curve: Curves.linear));
    }
    _idleCtrl.repeat(reverse: true);
    _arcCtrl.reset();
    _arcAnim = Tween<double>(begin: 0, end: hs / 100.0)
        .animate(CurvedAnimation(parent: _arcCtrl, curve: Curves.easeOutCubic));
    _faceCtrl.reset();
    _entryCtrl.reset();
    _entryCtrl.forward().then((_) {
      _arcCtrl.forward().then((_) => _faceCtrl.forward());
    });
    setState(() {});
  }

  @override
  void dispose() {
    _arcCtrl.dispose();
    _entryCtrl.dispose();
    _idleCtrl.dispose();
    _glowCtrl.dispose();
    _faceCtrl.dispose();
    _blinkCtrl.dispose();
    _breatheCtrl.dispose();
    super.dispose();
  }

  Color get _color {
    final hs = widget.healthScore;
    if (hs >= 80) return const Color(0xFF00E676);
    if (hs >= 60) return const Color(0xFF8BC34A);
    if (hs >= 40) return const Color(0xFFFFB300);
    return const Color(0xFFFF5252);
  }

  Color get _colorDim => _color.withOpacity(0.25);

  String get _label {
    final hs = widget.healthScore;
    if (hs >= 80) return 'Excellent Health!';
    if (hs >= 60) return 'Good Condition';
    if (hs >= 40) return 'Needs Attention';
    return 'Critical — Act Now!';
  }

  String get _sublabel {
    final hs = widget.healthScore;
    if (hs >= 80) return 'Your crop is thriving 🌿 Keep it up!';
    if (hs >= 60) return 'Minor issues detected — monitor closely';
    if (hs >= 40) return 'Moderate concern — follow treatments below';
    return 'Severe health issues — immediate action needed!';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge(
          [_entryAnim, _arcAnim, _idleAnim, _glowAnim, _faceCtrl, _blinkAnim, _breatheAnim]),
      builder: (_, __) {
        final isHappy = widget.healthScore >= 60;
        return Transform.scale(
          scale: _entryAnim.value,
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: LinearGradient(
                colors: [
                  const Color(0xFF0D1B0F),
                  _color.withOpacity(0.07),
                ],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
              border: Border.all(
                color: _color.withOpacity(_glowAnim.value * 0.6),
                width: 1.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: _color.withOpacity(_glowAnim.value * 0.25),
                  blurRadius: 28,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: Column(children: [
              // ── Arc gauge + meter image centered ──────────────
              SizedBox(
                height: 200,
                child: Stack(alignment: Alignment.center, children: [

                  // Outer glow ring
                  Container(
                    width: 180, height: 180,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: _color.withOpacity(_glowAnim.value * 0.3),
                          blurRadius: 32,
                          spreadRadius: 6,
                        ),
                      ],
                    ),
                  ),

                  // Arc track + sweep
                  SizedBox(
                    width: 190, height: 190,
                    child: CustomPaint(
                      painter: _ArcGaugePainter(
                        progress: _arcAnim.value,
                        trackColor: _colorDim,
                        sweepColor: _color,
                        glowOpacity: _glowAnim.value,
                      ),
                    ),
                  ),

                  // Drawn expression — replaces the old four PNG/GIF assets
                  // (one of which, health_extreme.png, turned out to be an
                  // unrelated New-Year's-clock image, not a health face at
                  // all). Tiers now match _color/_label exactly: ≥80
                  // excellent, ≥60 good, ≥40 needs-attention, <40 critical.
                  // Motion (bounce/shake/sway) still applied on top.
                  Transform.translate(
                    offset: isHappy
                        ? Offset(0, _idleAnim.value)
                        : Offset(_idleAnim.value, 0),
                    child: Transform.rotate(
                      angle: isHappy ? 0.0 : (_idleAnim.value / 60.0),
                      child: SizedBox(
                        width: 160,
                        height: 160,
                        child: CustomPaint(
                          painter: _HealthFacePainter(
                            healthScore: widget.healthScore,
                            color: _color,
                            blink: _blinkAnim.value,
                            breathe: _breatheAnim.value,
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Score in center bottom of arc
                  Positioned(
                    bottom: 4,
                    child: FadeTransition(
                      opacity: _faceCtrl,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(
                            begin: 0,
                            end: widget.healthScore.toDouble()),
                        duration: const Duration(milliseconds: 1600),
                        curve: Curves.easeOut,
                        builder: (_, v, __) => TX(
                          '${v.toInt()}',
                          style: TextStyle(
                            color: _color,
                            fontSize: 38,
                            fontWeight: FontWeight.w900,
                            shadows: [
                              Shadow(
                                  color: _color.withOpacity(0.6),
                                  blurRadius: 12),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),

              const SizedBox(height: 4),

              // ── Label & sublabel ───────────────────────────────
              FadeTransition(
                opacity: _faceCtrl,
                child: Column(children: [
                  TX(
                    _label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _color,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.3,
                      shadows: [
                        Shadow(
                            color: _color.withOpacity(0.4),
                            blurRadius: 10),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: _color.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(14),
                      border:
                          Border.all(color: _color.withOpacity(0.2)),
                    ),
                    child: TX(
                      _sublabel,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.85),
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        height: 1.4,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Score pills row
                  Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                    _ScorePill('Score', '${widget.healthScore}/100', _color),
                    const SizedBox(width: 10),
                    _ScorePill('Status', _label.split('!').first.trim(), _color),
                  ]),
                ]),
              ),
            ]),
          ),
        );
      },
    );
  }
}

// ── Score pill chip ────────────────────────────────────────────────────────
class _ScorePill extends StatelessWidget {
  final String label, value;
  final Color color;
  const _ScorePill(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.35), width: 1.2),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        TX(label,
            style: TextStyle(
                color: color.withOpacity(0.7),
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5)),
        const SizedBox(height: 2),
        TX(value,
            style: TextStyle(
                color: color,
                fontSize: 14,
                fontWeight: FontWeight.w900)),
      ]),
    );
  }
}

// ── Arc gauge painter ──────────────────────────────────────────────────────
class _ArcGaugePainter extends CustomPainter {
  final double progress;      // 0.0 – 1.0
  final Color trackColor;
  final Color sweepColor;
  final double glowOpacity;

  const _ArcGaugePainter({
    required this.progress,
    required this.trackColor,
    required this.sweepColor,
    required this.glowOpacity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + 10;
    final radius = size.width * 0.44;
    const strokeW = 14.0;

    // Arc spans 220° centered at bottom, starting from bottom-left
    const startDeg = 160.0;   // degrees from 3-o'clock
    const sweepDeg = 220.0;

    const startRad = startDeg * pi / 180;
    const sweepRad = sweepDeg * pi / 180;

    final rect = Rect.fromCircle(
        center: Offset(cx, cy), radius: radius);

    // Track (background arc)
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, startRad, sweepRad, false, trackPaint);

    // Glow layer
    if (progress > 0) {
      final glowPaint = Paint()
        ..color = sweepColor.withOpacity(glowOpacity * 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW + 8
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      canvas.drawArc(
          rect, startRad, sweepRad * progress, false, glowPaint);
    }

    // Sweep (colored progress)
    if (progress > 0) {
      // Gradient-like: draw with color that shifts green→yellow→red
      final sweepPaint = Paint()
        ..color = sweepColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
          rect, startRad, sweepRad * progress, false, sweepPaint);
    }

    // Tick marks
    for (int i = 0; i <= 10; i++) {
      final tickProgress = i / 10.0;
      final tickAngle = startRad + sweepRad * tickProgress;
      final inner = radius - strokeW * 0.9;
      final outer = radius + strokeW * 0.3;
      final isMajor = i % 5 == 0;
      final p1 = Offset(cx + inner * cos(tickAngle), cy + inner * sin(tickAngle));
      final p2 = Offset(cx + outer * cos(tickAngle), cy + outer * sin(tickAngle));
      canvas.drawLine(
          p1, p2,
          Paint()
            ..color = (tickProgress <= progress ? sweepColor : trackColor)
                .withOpacity(isMajor ? 0.9 : 0.4)
            ..strokeWidth = isMajor ? 2.5 : 1.2
            ..strokeCap = StrokeCap.round);
    }

    // Needle tip dot at current progress
    if (progress > 0) {
      final tipAngle = startRad + sweepRad * progress;
      final tipX = cx + radius * cos(tipAngle);
      final tipY = cy + radius * sin(tipAngle);
      canvas.drawCircle(
          Offset(tipX, tipY),
          strokeW * 0.7,
          Paint()
            ..color = sweepColor
            ..style = PaintingStyle.fill);
      canvas.drawCircle(
          Offset(tipX, tipY),
          strokeW * 0.35,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.fill);
    }
  }

  @override
  bool shouldRepaint(_ArcGaugePainter o) =>
      o.progress != progress || o.sweepColor != sweepColor ||
      o.glowOpacity != glowOpacity;
}

// ═══════════════════════════════════════════════════════════════════════════
//  HEALTH FACE — drawn expression, replacing the old 4 PNG/GIF assets
//  (health_extreme/happy/moderate/sad.png + the gifs/ set). One of those,
//  health_extreme.png, turned out to be an unrelated New-Year's-clock
//  image — a mismatched asset, not a design choice — so rather than source
//  4 new images, this draws the face directly and ties its expression to
//  the exact same score thresholds as _color/_label (≥80/≥60/≥40), instead
//  of the old image-selection code's different (≥90/≥70/≥40) cutoffs.
//
//  Tier 0 (≥80, Excellent) — closed happy-arc eyes, wide open smile, blush,
//                            small sparkle accents
//  Tier 1 (≥60, Good)      — round open eyes, gentle upward smile, blush
//  Tier 2 (≥40, Attention) — flat line eyes, straight/neutral mouth
//  Tier 3 (<40, Critical)  — downward-angled worried eyes, frown, a small
//                            drooping accent
// ═══════════════════════════════════════════════════════════════════════════
class _HealthFacePainter extends CustomPainter {
  final int healthScore;
  final Color color;
  final double blink;    // 0 = eyes fully open, 1 = fully closed
  final double breathe;  // 0..1 slow idle pulse, same across all tiers

  const _HealthFacePainter({
    required this.healthScore,
    required this.color,
    required this.blink,
    required this.breathe,
  });

  int get _tier => healthScore >= 80 ? 0 : healthScore >= 60 ? 1 : healthScore >= 40 ? 2 : 3;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2 + 6);
    final r = (size.width / 2 - 8) * (0.96 + 0.04 * breathe);
    final tier = _tier;

    final facePaint = Paint()..color = color.withOpacity(0.14);
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round;
    final fillStrokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    canvas.drawCircle(center, r, facePaint);
    canvas.drawCircle(center, r, strokePaint);

    final eyeDx = r * 0.36;
    final eyeDy = center.dy - r * 0.16;
    final leftEye = Offset(center.dx - eyeDx, eyeDy);
    final rightEye = Offset(center.dx + eyeDx, eyeDy);
    final eyeR = r * 0.14;

    // Blush — only the happier tiers get cheeks.
    if (tier <= 1) {
      final blush = Paint()..color = color.withOpacity(0.22);
      canvas.drawCircle(Offset(center.dx - r * 0.58, center.dy + r * 0.22), r * 0.13, blush);
      canvas.drawCircle(Offset(center.dx + r * 0.58, center.dy + r * 0.22), r * 0.13, blush);
    }

    // Eyes — shape depends on tier; blink temporarily flattens tiers 1-2
    // (tier 0's closed happy-arc eyes and tier 3's already-narrow worried
    // eyes don't need a separate blink squash).
    for (final eye in [leftEye, rightEye]) {
      switch (tier) {
        case 0: // Excellent — closed happy arc "⌣"
          final path = Path()
            ..moveTo(eye.dx - eyeR, eye.dy)
            ..quadraticBezierTo(eye.dx, eye.dy + eyeR * 1.3, eye.dx + eyeR, eye.dy);
          canvas.drawPath(path, strokePaint);
          break;
        case 1: // Good — round open eye with pupil, blinks shut briefly
          final openness = 1.0 - blink;
          if (openness > 0.08) {
            canvas.save();
            canvas.translate(eye.dx, eye.dy);
            canvas.scale(1.0, openness.clamp(0.08, 1.0));
            canvas.drawCircle(Offset.zero, eyeR, fillStrokePaint);
            canvas.restore();
          } else {
            canvas.drawLine(Offset(eye.dx - eyeR, eye.dy), Offset(eye.dx + eyeR, eye.dy), strokePaint);
          }
          break;
        case 2: // Needs attention — flat neutral line, still blinks
          final openness = 1.0 - blink * 0.7;
          canvas.drawLine(
            Offset(eye.dx - eyeR * openness, eye.dy),
            Offset(eye.dx + eyeR * openness, eye.dy),
            strokePaint,
          );
          break;
        default: // Critical — worried, angled-down half-lidded eyes
          final path = Path()
            ..moveTo(eye.dx - eyeR, eye.dy - eyeR * 0.3)
            ..quadraticBezierTo(eye.dx, eye.dy + eyeR * 0.5, eye.dx + eyeR, eye.dy + eyeR * 0.55);
          canvas.drawPath(path, strokePaint);
      }
    }

    // Eyebrows for the two less-happy tiers — a small furrow reads as
    // "concerned" much more clearly than eyes alone.
    if (tier >= 2) {
      final browTilt = tier == 2 ? 0.10 : 0.22;
      for (final side in [-1, 1]) {
        final base = Offset(center.dx + side * eyeDx, eyeDy - r * 0.22);
        canvas.drawLine(
          base + Offset(-r * 0.14, side < 0 ? -r * browTilt : r * browTilt),
          base + Offset(r * 0.14, side < 0 ? r * browTilt : -r * browTilt),
          strokePaint,
        );
      }
    }

    // Mouth — one curve whose direction/depth carries the whole
    // expression change between tiers.
    final mouthY = center.dy + r * 0.40;
    final mouthHalfW = r * 0.42;
    final mouthPath = Path()..moveTo(center.dx - mouthHalfW, mouthY);
    switch (tier) {
      case 0: // wide open joyful smile
        mouthPath.quadraticBezierTo(center.dx, mouthY + r * 0.55, center.dx + mouthHalfW, mouthY);
        canvas.drawPath(mouthPath, strokePaint);
        final fillPath = Path.from(mouthPath)..close();
        canvas.drawPath(fillPath, Paint()..color = color.withOpacity(0.30));
        break;
      case 1: // gentle smile
        mouthPath.quadraticBezierTo(center.dx, mouthY + r * 0.28, center.dx + mouthHalfW, mouthY);
        canvas.drawPath(mouthPath, strokePaint);
        break;
      case 2: // flat, neutral
        canvas.drawLine(Offset(center.dx - mouthHalfW * 0.8, mouthY),
            Offset(center.dx + mouthHalfW * 0.8, mouthY), strokePaint);
        break;
      default: // frown
        mouthPath.quadraticBezierTo(center.dx, mouthY - r * 0.30, center.dx + mouthHalfW, mouthY);
        canvas.drawPath(mouthPath, strokePaint);
    }

    // Accents — sparkle for excellent, a small worry-drop for critical.
    if (tier == 0) {
      final sparklePaint = Paint()..color = color.withOpacity(0.8);
      _drawSparkle(canvas, Offset(center.dx + r * 0.85, center.dy - r * 0.75), r * 0.10, sparklePaint);
      _drawSparkle(canvas, Offset(center.dx - r * 0.95, center.dy - r * 0.35), r * 0.07, sparklePaint);
    } else if (tier == 3) {
      final dropPaint = Paint()..color = color.withOpacity(0.55);
      final dropPath = Path()
        ..moveTo(center.dx + r * 0.78, center.dy - r * 0.55)
        ..quadraticBezierTo(center.dx + r * 0.92, center.dy - r * 0.30,
            center.dx + r * 0.78, center.dy - r * 0.12)
        ..quadraticBezierTo(center.dx + r * 0.64, center.dy - r * 0.30,
            center.dx + r * 0.78, center.dy - r * 0.55);
      canvas.drawPath(dropPath, dropPaint);
    }
  }

  void _drawSparkle(Canvas canvas, Offset center, double size, Paint paint) {
    final path = Path()
      ..moveTo(center.dx, center.dy - size)
      ..lineTo(center.dx + size * 0.28, center.dy - size * 0.28)
      ..lineTo(center.dx + size, center.dy)
      ..lineTo(center.dx + size * 0.28, center.dy + size * 0.28)
      ..lineTo(center.dx, center.dy + size)
      ..lineTo(center.dx - size * 0.28, center.dy + size * 0.28)
      ..lineTo(center.dx - size, center.dy)
      ..lineTo(center.dx - size * 0.28, center.dy - size * 0.28)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_HealthFacePainter old) =>
      old.healthScore != healthScore ||
      old.color != color ||
      old.blink != blink ||
      old.breathe != breathe;
}