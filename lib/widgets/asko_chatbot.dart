import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import '../config/app_env.dart';
import '../constants/app_constants.dart';
import '../screens/alert_feed_screen.dart';
import '../services/weather_service.dart';
import '../services/soil_param_api.dart';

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
      builder: (_) => _AskOSheet(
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/images/asko_chatbot.gif',
              width: 72,
              height: 72,
              fit: BoxFit.contain,
            ),
            // Static cloud badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.92),
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.15),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Text('☁️', style: TextStyle(fontSize: 9)),
                const SizedBox(width: 3),
                Text('Ask O',
                    style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w900,
                      color: const Color(0xFF1565C0),
                      letterSpacing: 0.3,
                    )),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
//  CHAT SHEET
// ─────────────────────────────────────────────────────────────────────────
class _AskOSheet extends StatefulWidget {
  final FieldModel field;
  final WeatherData? weather;
  final List<ActionableAlert> alerts;

  const _AskOSheet({
    required this.field,
    this.weather,
    this.alerts = const [],
  });

  @override
  State<_AskOSheet> createState() => _AskOSheetState();
}

class _AskOSheetState extends State<_AskOSheet>
    with SingleTickerProviderStateMixin {
  final List<_AskOMessage> _messages = [];
  final TextEditingController _ctrl = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _loading = false;
  bool _contextLoaded = false;
  Uint8List? _attachedImage;
  String? _attachedImageName;
  String _soilSummary = '';
  late AnimationController _typingCtrl;

  // Colour palette
  static const _blue     = Color(0xFF1565C0);
  static const _green    = Color(0xFF2E7D32);
  static const _bgLight  = Color(0xFFF0F6FF);
  static const _bgDark   = Color(0xFF0D1B2A);

  // Quick prompts
  static const _quickPrompts = [
    ('🌱', 'Crop health?'),
    ('🪲', 'Pest risk?'),
    ('💧', 'Water status?'),
    ('🌿', 'Fertilizer advice?'),
    ('🌡️', 'Weather impact?'),
    ('🔬', 'Soil analysis?'),
  ];

  @override
  void initState() {
    super.initState();
    _typingCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat();
    _addWelcome();
    _loadContext();
  }

  @override
  void dispose() {
    _typingCtrl.dispose();
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _addWelcome() {
    _messages.add(_AskOMessage(
      text: '🌾 Hello! I\'m **Ask O**, your personal farm AI.\n\n'
          'I\'ve connected to your field **${widget.field.name}** and '
          'I\'m loading your soil, weather & alerts data now...\n\n'
          'Ask me anything about your farm! 🚜',
      isUser: false,
      timestamp: DateTime.now(),
    ));
  }

  Future<void> _loadContext() async {
    try {
      // Fetch soil NPK
      final npk = await SoilParamApi.fetchNpk(
        plotName: widget.field.plotNameForAnalysis,
        plantationDate: widget.field.plantationDate,
      ).timeout(const Duration(seconds: 20));

      _soilSummary =
          'Soil NPK — N:${npk.soilN.toStringAsFixed(1)} mg/kg, '
          'P:${npk.soilP.toStringAsFixed(1)} mg/kg, '
          'K:${npk.soilK.toStringAsFixed(1)} mg/kg, '
          'GNDVI:${npk.gndvi.toStringAsFixed(2)}';
    } catch (_) {
      _soilSummary = 'Soil data unavailable';
    }
    if (!mounted) return;
    setState(() => _contextLoaded = true);
    // Update welcome with context loaded confirmation
    _messages.add(_AskOMessage(
      text: '✅ Farm data loaded! I now have your:\n'
          '• Soil nutrients (NPK)\n'
          '• Current weather\n'
          '• Active alerts (${widget.alerts.length})\n\n'
          'What would you like to know?',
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
- Active alerts:
$alertsStr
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
          const Text('Attach Image', style: TextStyle(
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
                  Text('Camera', style: TextStyle(
                      color: _blue, fontWeight: FontWeight.w700, fontSize: 13)),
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
                  Text('Gallery', style: TextStyle(
                      color: _green, fontWeight: FontWeight.w700, fontSize: 13)),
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

  Future<void> _send(String text) async {
    final img = _attachedImage;
    final hasImg = img != null;
    if (text.trim().isEmpty && !hasImg) return;
    _ctrl.clear();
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

    try {
      final apiKey = AppEnv.geminiApiKey;
      if (apiKey.isEmpty) {
        _addBot('⚠️ Gemini API key not configured. Please add GEMINI_API_KEY to your .env file.');
        return;
      }

      final url = AppEnv.geminiGenerateContentUrl(model: 'gemini-2.5-flash');

      final List<Map<String, dynamic>> parts = [];

      final prompt = '''
You are Ask O, a farm AI assistant in the CropO app. Answer farming, agriculture, AND weather/rain/climate questions — weather directly affects farming decisions.

Rules:
- Be SHORT and DIRECT. Max 4-5 lines. No essays.
- For simple questions: 1-2 sentences only.
- For diagnosis/treatment: 3 bullet points max.
- Never repeat the question. No filler like "Great question!" or "Certainly!".
- If image attached: look carefully and give a direct practical answer. For sky/cloud images, estimate rain likelihood based on cloud type and coverage.
- Always finish your sentence completely.

Farm data: ${_buildContext()}

${text.trim().isNotEmpty ? text.trim() : 'Analyze this image briefly and give one key observation.'}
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
            'maxOutputTokens': 400,
          },
        }),
      ).timeout(const Duration(seconds: 60));

      if (resp.statusCode == 200) {
        final j = jsonDecode(resp.body) as Map<String, dynamic>;
        final candidates = j['candidates'] as List?;
        final reply = candidates != null && candidates.isNotEmpty
            ? (candidates.first['content']['parts'] as List).first['text'] as String
            : 'Sorry, no response received.';
        _addBot(reply);
      } else {
        _addBot('⚠️ Gemini error (${resp.statusCode}). Please try again.');
      }
    } catch (e) {
      _addBot('⚠️ Connection error. Please check internet and try again.');
    }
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
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
      height: h * 0.94,
      decoration: const BoxDecoration(
        color: _bgLight,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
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
              width: 50, height: 50,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF2E7D32).withOpacity(0.6), width: 2.5),
                boxShadow: [BoxShadow(color: const Color(0xFF2E7D32).withOpacity(0.4), blurRadius: 12)],
              ),
              child: ClipOval(
                child: Image.asset(
                  'assets/images/asko_logo.png',
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Ask O',
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 18,
                        letterSpacing: 0.5)),
                Text(
                  'Farm AI • ${widget.field.name}',
                  style: TextStyle(
                      color: Colors.white.withOpacity(0.65),
                      fontSize: 11, fontWeight: FontWeight.w500),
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
                Text(
                  _contextLoaded ? 'Ready' : 'Loading...',
                  style: TextStyle(
                      color: _contextLoaded
                          ? const Color(0xFF69F0AE)
                          : Colors.orange,
                      fontSize: 10, fontWeight: FontWeight.w800),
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

        // ── Quick prompts row ──────────────────────────────────────
        SizedBox(
          height: 40,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _quickPrompts.length,
            itemBuilder: (_, i) {
              final (emoji, label) = _quickPrompts[i];
              return GestureDetector(
                onTap: () => _send('$emoji $label'),
                child: Container(
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        _blue.withOpacity(0.08),
                        _green.withOpacity(0.08),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: _blue.withOpacity(0.25), width: 1.2),
                  ),
                  child: Text(
                    '$emoji $label',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _blue),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),

        // ── Messages ───────────────────────────────────────────────
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            itemCount: _messages.length + (_loading ? 1 : 0),
            itemBuilder: (_, i) {
              if (i == _messages.length && _loading) {
                return _TypingBubble(ctrl: _typingCtrl);
              }
              return _MessageBubble(msg: _messages[i]);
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
                    fontSize: 13.5, color: Color(0xFF1A1A2E)),
                decoration: InputDecoration(
                  hintText: _attachedImage != null
                      ? 'Add a message (optional)…'
                      : 'Ask about your farm…',
                  hintStyle: TextStyle(
                      color: Colors.grey.shade400, fontSize: 13),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(vertical: 14),
                ),
                onSubmitted: _send,
                textInputAction: TextInputAction.send,
              ),
            ),
            const SizedBox(width: 8),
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
                child: Icon(
                  _attachedImage != null ? Icons.send_rounded : Icons.send_rounded,
                  color: Colors.white, size: 18),
              ),
            ),
          ]),
        ),
      ]),
      ), // end Container
    ); // end Padding
  }
}

// ─────────────────────────────────────────────────────────────────────────
//  MESSAGE BUBBLE
// ─────────────────────────────────────────────────────────────────────────
class _MessageBubble extends StatelessWidget {
  final _AskOMessage msg;
  const _MessageBubble({required this.msg});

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
              width: 34, height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF2E7D32).withOpacity(0.4), width: 1.5),
              ),
              child: ClipOval(
                child: Image.asset(
                  'assets/images/asko_logo.png',
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 14),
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
                    _buildFormattedText(msg.text, isUser, botTextColor),
                ],
              ),
            ),
          ),
          if (isUser) const SizedBox(width: 6),
        ],
      ),
    );
  }

  // Renders bot messages with paragraph formatting, numbered lists, bullets, bold
  Widget _buildFormattedText(String text, bool isUser, Color botColor) {
    if (isUser) {
      return RichText(
        text: TextSpan(
          style: const TextStyle(fontSize: 15, height: 1.6, fontWeight: FontWeight.w500, color: Colors.white),
          children: _parseText(text, Colors.white),
        ),
      );
    }

    // Split into paragraphs/lines for structured rendering
    final lines = text.split('\n');
    final widgets = <Widget>[];
    bool prevWasEmpty = false;

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) {
        if (!prevWasEmpty && i < lines.length - 1) {
          widgets.add(const SizedBox(height: 8));
          prevWasEmpty = true;
        }
        continue;
      }
      prevWasEmpty = false;

      // Numbered list: "1. " "2. " etc
      final numMatch = RegExp(r'^(\d+)\. (.+)\$').firstMatch(line);
      if (numMatch != null) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 22, height: 22,
              margin: const EdgeInsets.only(right: 8, top: 1),
              decoration: BoxDecoration(
                color: const Color(0xFF1565C0).withOpacity(0.12),
                shape: BoxShape.circle,
              ),
              child: Center(child: Text(numMatch.group(1)!,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
                      color: Color(0xFF1565C0)))),
            ),
            Expanded(child: RichText(
              text: TextSpan(
                style: const TextStyle(fontSize: 15, height: 1.6, color: Color(0xFF1A2A3A), fontWeight: FontWeight.w500),
                children: _parseText(numMatch.group(2)!, botColor),
              ),
            )),
          ]),
        ));
        continue;
      }

      // Bullet: "- " "• "
      if (line.startsWith('- ') || line.startsWith('• ')) {
        final bulletText = line.startsWith('- ') ? line.substring(2) : line.substring(2);
        widgets.add(Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 6, height: 6,
              margin: const EdgeInsets.only(top: 8, right: 10),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF2E7D32),
              ),
            ),
            Expanded(child: RichText(
              text: TextSpan(
                style: const TextStyle(fontSize: 15, height: 1.6, color: Color(0xFF1A2A3A), fontWeight: FontWeight.w500),
                children: _parseText(bulletText, botColor),
              ),
            )),
          ]),
        ));
        continue;
      }

      // Emoji header lines (🔍 **Diagnosis** etc) — render as section header
      if (line.length > 2 && RegExp(r'^[\u{1F300}-\u{1FFFF}\u{2600}-\u{26FF}\u{2700}-\u{27BF}]', unicode: true).hasMatch(line)) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 3),
          child: RichText(
            text: TextSpan(
              style: const TextStyle(fontSize: 15.5, height: 1.5, fontWeight: FontWeight.w800, color: Color(0xFF0D1B2A)),
              children: _parseText(line, const Color(0xFF0D1B2A)),
            ),
          ),
        ));
        continue;
      }

      // Normal paragraph
      widgets.add(Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: RichText(
          text: TextSpan(
            style: const TextStyle(fontSize: 15, height: 1.65, color: Color(0xFF1A2A3A), fontWeight: FontWeight.w400),
            children: _parseText(line, botColor),
          ),
        ),
      ));
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
        children: widgets);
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
  final String text;
  final bool isUser;
  final DateTime timestamp;
  final Uint8List? imageBytes;

  const _AskOMessage({
    required this.text,
    required this.isUser,
    required this.timestamp,
    this.imageBytes,
  });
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
      // Fast aggressive shake for critical/sad score
      _idleAnim = Tween<double>(begin: -10, end: 10)
          .animate(CurvedAnimation(parent: _idleCtrl, curve: Curves.linear));
    }
    _idleCtrl.repeat(reverse: true);

    // 5. Glow pulse
    _glowCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600))
      ..repeat(reverse: true);
    _glowAnim = Tween<double>(begin: 0.3, end: 1.0)
        .animate(CurvedAnimation(parent: _glowCtrl, curve: Curves.easeInOut));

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
      // Fast aggressive shake for critical/sad score
      _idleAnim = Tween<double>(begin: -10, end: 10)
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
          [_entryAnim, _arcAnim, _idleAnim, _glowAnim, _faceCtrl]),
      builder: (_, __) {
        final hs = widget.healthScore;
        final isHappy = hs >= 80;
        final isSad   = hs < 40;

        return Transform.scale(
          scale: _entryAnim.value,
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: LinearGradient(
                colors: [const Color(0xFF0D1B0F), _color.withOpacity(0.09)],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
              border: Border.all(
                color: _color.withOpacity(_glowAnim.value * 0.55),
                width: 1.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: _color.withOpacity(_glowAnim.value * 0.22),
                  blurRadius: 28, spreadRadius: 2,
                ),
              ],
            ),
            child: Column(children: [
              // ── Character + Arc ──────────────────────────────────
              SizedBox(
                height: 220,
                child: Stack(alignment: Alignment.center, children: [
                  // Arc gauge behind character
                  SizedBox(
                    width: 200, height: 200,
                    child: CustomPaint(
                      painter: _ArcGaugePainter(
                        progress: _arcAnim.value,
                        trackColor: _colorDim,
                        sweepColor: _color,
                        glowOpacity: _glowAnim.value,
                      ),
                    ),
                  ),

                  // Glow halo
                  Container(
                    width: 180, height: 180,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: _color.withOpacity(_glowAnim.value * 0.28),
                          blurRadius: 40, spreadRadius: 8,
                        ),
                      ],
                    ),
                  ),

                  // Character image — floats above arc, no container/clipping
                  Transform.translate(
                    offset: isSad
                        ? Offset(_idleAnim.value * 1.5, 0)
                        : Offset(0, _idleAnim.value * 0.6),
                    child: Transform.rotate(
                      angle: isSad ? (_idleAnim.value / 45.0) : 0.0,
                      child: Image.asset(
                        isHappy
                            ? 'assets/images/meter_happy.png'
                            : isSad
                                ? 'assets/images/meter_sad.png'
                                : 'assets/images/meter_moderate.png',
                        width: 160,
                        height: 160,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),

                  // Animated score counter bottom-center
                  Positioned(
                    bottom: 0,
                    child: FadeTransition(
                      opacity: _faceCtrl,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: hs.toDouble()),
                        duration: const Duration(milliseconds: 1600),
                        curve: Curves.easeOut,
                        builder: (_, v, __) => Text(
                          '${v.toInt()}',
                          style: TextStyle(
                            color: _color,
                            fontSize: 40,
                            fontWeight: FontWeight.w900,
                            shadows: [
                              Shadow(color: _color.withOpacity(0.6), blurRadius: 14),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),

              const SizedBox(height: 4),

              // ── Label & sublabel ────────────────────────────────
              FadeTransition(
                opacity: _faceCtrl,
                child: Column(children: [
                  Text(
                    _label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _color,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.3,
                      shadows: [
                        Shadow(color: _color.withOpacity(0.4), blurRadius: 10),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: _color.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _color.withOpacity(0.2)),
                    ),
                    child: Text(
                      _sublabel,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.85),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        height: 1.4,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    _ScorePill('Score', '$hs/100', _color),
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
        Text(label,
            style: TextStyle(
                color: color.withOpacity(0.7),
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5)),
        const SizedBox(height: 2),
        Text(value,
            style: TextStyle(
                color: color,
                fontSize: 13,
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

    final startRad = startDeg * pi / 180;
    final sweepRad = sweepDeg * pi / 180;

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
