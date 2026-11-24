import 'dart:convert';
import '../utils/mixpanel_events.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../constants/app_constants.dart' show AppColors;
import '../utils/mixpanel_events.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  FARM 3D VIEW SCREEN
//
//  Hosts the three.js scene (assets/three/farm_3d.html, loaded via
//  loadFlutterAsset so it works fully offline — three.js itself is
//  bundled as a local asset, not fetched from a CDN, since farmers are
//  often on weak rural connectivity).
//
//  Two independent touch zones, both handled natively in Flutter (not by
//  the WebView's own touch handling) so a thumb on each at the same time
//  doesn't fight over a single touch stream:
//    - Right-hand look-drag zone (right ~60% of the screen): reports raw
//      drag deltas into the page via `window.applyLookDelta(dx, dy)`.
//    - Left-hand virtual joystick (bottom-left): streams a held direction
//      into the page via `window.setMove(x, z)` while the thumb is down.
// ═══════════════════════════════════════════════════════════════════════════

class Farm3DViewScreen extends StatefulWidget {
  final String fieldName;
  final String? groundTextureDataUrl; // data:image/png;base64,...
  final double groundWidthM;
  final double groundHeightM;
  final double groundOffsetX; // local-meter offset of the imagery raster center
  final double groundOffsetZ;
  final List<Map<String, double>> polygon; // [{x,z}]
  final List<Map<String, dynamic>> crops;  // [{x,z,rot,scale,archetype}]
  final List<Map<String, dynamic>> trees;  // [{x,z,radius,detected}]
  final List<Map<String, double>> wells;   // [{x,z}]

  const Farm3DViewScreen({
    super.key,
    required this.fieldName,
    required this.groundTextureDataUrl,
    required this.groundWidthM,
    required this.groundHeightM,
    required this.groundOffsetX,
    required this.groundOffsetZ,
    required this.polygon,
    required this.crops,
    required this.trees,
    required this.wells,
  });

  @override
  State<Farm3DViewScreen> createState() => _Farm3DViewScreenState();
}

class _Farm3DViewScreenState extends State<Farm3DViewScreen> {
  static const String _prefsSensitivityKey = 'farm3d_look_sensitivity';
  static const String _prefsSpeedKey = 'farm3d_walk_speed';
  static const double _defaultSensitivity = 1.0; // matches farm_3d.html default
  static const double _defaultSpeed = 3.2;       // matches farm_3d.html default

  late final WebViewController _controller;
  bool _sceneReady = false;
  bool _sentInit = false;

  double _lookSensitivity = _defaultSensitivity;
  double _walkSpeed = _defaultSpeed;

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: '3D Farm View');
    SystemChrome.setPreferredOrientations(
        [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0x00000000))
      ..addJavaScriptChannel('FlutterReady', onMessageReceived: (msg) {
        _sceneReady = true;
        _sendInitIfReady();
      })
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) {
          // Fallback in case the page-load JS message channel timing
          // differs by platform — page finishing is itself a reasonable
          // signal three.js is parsed and initScene is callable.
          _sceneReady = true;
          _sendInitIfReady();
        },
      ))
      ..loadFlutterAsset('assets/three/farm_3d.html');

    _loadSavedPreferences();
  }

  Future<void> _loadSavedPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedSensitivity = prefs.getDouble(_prefsSensitivityKey);
      final savedSpeed = prefs.getDouble(_prefsSpeedKey);
      if (!mounted) return;
      setState(() {
        if (savedSensitivity != null) _lookSensitivity = savedSensitivity;
        if (savedSpeed != null) _walkSpeed = savedSpeed;
      });
      // Values may load after the scene already initialised with defaults —
      // push them to the page either way, once it's ready to receive them.
      _applyLiveSettings();
    } catch (_) {
      // Non-fatal — the scene just keeps its built-in defaults.
    }
  }

  void _applyLiveSettings() {
    if (!_sentInit) return;
    _controller.runJavaScript('window.setLookSensitivity($_lookSensitivity);');
    _controller.runJavaScript('window.setWalkSpeed($_walkSpeed);');
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  void _sendInitIfReady() {
    if (_sentInit || !_sceneReady || !mounted) return;
    _sentInit = true;
    final payload = {
      'groundWidthM': widget.groundWidthM,
      'groundHeightM': widget.groundHeightM,
      'groundOffsetX': widget.groundOffsetX,
      'groundOffsetZ': widget.groundOffsetZ,
      'groundTextureDataUrl': widget.groundTextureDataUrl,
      'polygon': widget.polygon,
      'crops': widget.crops,
      'trees': widget.trees,
      'wells': widget.wells,
    };
    final json = jsonEncode(jsonEncode(payload)); // double-encode: safe JS string literal
    _controller.runJavaScript('window.initScene($json);');
    // Apply whatever sensitivity/speed is already loaded (defaults, or a
    // saved preference that arrived before the scene finished initialising).
    _applyLiveSettings();
  }

  void _setMove(double x, double z) {
    if (!_sentInit) return;
    _controller.runJavaScript('window.setMove($x, $z);');
  }

  void _applyLookDelta(double dx, double dy) {
    if (!_sentInit) return;
    _controller.runJavaScript('window.applyLookDelta($dx, $dy);');
  }

  Future<void> _updateLookSensitivity(double value) async {
    setState(() => _lookSensitivity = value);
    _controller.runJavaScript('window.setLookSensitivity($value);');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_prefsSensitivityKey, value);
  }

  Future<void> _updateWalkSpeed(double value) async {
    setState(() => _walkSpeed = value);
    _controller.runJavaScript('window.setWalkSpeed($value);');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_prefsSpeedKey, value);
  }

  void _openSettingsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.black.withOpacity(0.88),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 40, height: 4,
              decoration: BoxDecoration(
                  color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 16),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('3D Walk Settings',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
            ),
            const SizedBox(height: 18),
            _settingsSlider(
              label: 'Look sensitivity',
              value: _lookSensitivity,
              min: 0.3, max: 2.5,
              onChanged: (v) {
                setSheetState(() {});
                _updateLookSensitivity(v);
              },
            ),
            const SizedBox(height: 14),
            _settingsSlider(
              label: 'Walk speed',
              value: _walkSpeed,
              min: 1.0, max: 8.0,
              suffix: ' m/s',
              onChanged: (v) {
                setSheetState(() {});
                _updateWalkSpeed(v);
              },
            ),
          ]),
        ),
      ),
    );
  }

  Widget _settingsSlider({
    required String label,
    required double value,
    required double min,
    required double max,
    String suffix = 'x',
    required ValueChanged<double> onChanged,
  }) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Text(label,
              style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600, fontSize: 13)),
        ),
        Text(
          suffix == ' m/s' ? '${value.toStringAsFixed(1)}$suffix' : '${value.toStringAsFixed(2)}$suffix',
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
        ),
      ]),
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          activeTrackColor: AppColors.primary,
          thumbColor: AppColors.primary,
          inactiveTrackColor: Colors.white24,
          overlayColor: AppColors.primary.withOpacity(0.2),
        ),
        child: Slider(value: value, min: min, max: max, onChanged: onChanged),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, constraints) {
          // The look-drag zone occupies the right side of the screen only —
          // it deliberately stops well short of the joystick's bottom-left
          // corner so a thumb on the joystick and a finger dragging to look
          // are two independent touches handled natively by Flutter,
          // instead of both fighting over the WebView's own touch stream.
          final lookZoneLeft = constraints.maxWidth * 0.40;

          return Stack(children: [
            WebViewWidget(controller: _controller),

            // ── Right-hand look-drag zone ────────────────────────────
            Positioned(
              left: lookZoneLeft, right: 0, top: 0, bottom: 0,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanUpdate: (d) => _applyLookDelta(d.delta.dx, d.delta.dy),
              ),
            ),

            // ── Exit button ──────────────────────────────────────────
            Positioned(
              top: 10, left: 10,
              child: _RoundIconButton(
                icon: Icons.close_rounded,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),

            // ── Settings button (sensitivity / speed) ────────────────
            Positioned(
              top: 10, right: 10,
              child: _RoundIconButton(
                icon: Icons.tune_rounded,
                onTap: _openSettingsSheet,
              ),
            ),

            // ── Field name chip ──────────────────────────────────────
            Positioned(
              top: 10,
              left: 0, right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(widget.fieldName,
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                ),
              ),
            ),

            // ── Virtual joystick — bottom-left ───────────────────────
            Positioned(
              left: 18, bottom: 18,
              child: _VirtualJoystick(onMove: _setMove),
            ),
          ]);
        }),
      ),
    );
  }
}

class _RoundIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _RoundIconButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 40, height: 40,
      decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.4), shape: BoxShape.circle),
      child: Icon(icon, color: Colors.white, size: 22),
    ),
  );
}

/// Simple two-axis virtual joystick. Reports normalized (x,z) in [-1,1]
/// continuously while the thumb is held, and (0,0) on release.
class _VirtualJoystick extends StatefulWidget {
  final void Function(double x, double z) onMove;
  const _VirtualJoystick({required this.onMove});

  @override
  State<_VirtualJoystick> createState() => _VirtualJoystickState();
}

class _VirtualJoystickState extends State<_VirtualJoystick> {
  static const double _baseRadius = 55;
  static const double _knobRadius = 26;
  Offset _knobOffset = Offset.zero;

  void _updateFromLocal(Offset local) {
    const center = Offset(_baseRadius, _baseRadius);
    var delta = local - center;
    const maxDist = _baseRadius - _knobRadius * 0.4;
    if (delta.distance > maxDist) {
      delta = Offset.fromDirection(delta.direction, maxDist);
    }
    setState(() => _knobOffset = delta);
    final nx = (delta.dx / maxDist).clamp(-1.0, 1.0).toDouble();
    final nz = (delta.dy / maxDist).clamp(-1.0, 1.0).toDouble();
    widget.onMove(nx, nz);
  }

  void _reset() {
    setState(() => _knobOffset = Offset.zero);
    widget.onMove(0, 0);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onPanStart: (d) => _updateFromLocal(d.localPosition),
      onPanUpdate: (d) => _updateFromLocal(d.localPosition),
      onPanEnd: (_) => _reset(),
      onPanCancel: _reset,
      child: SizedBox(
        width: _baseRadius * 2, height: _baseRadius * 2,
        child: Stack(alignment: Alignment.center, children: [
          Container(
            width: _baseRadius * 2, height: _baseRadius * 2,
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.28),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withOpacity(0.4), width: 1.5),
            ),
          ),
          Transform.translate(
            offset: _knobOffset,
            child: Container(
              width: _knobRadius * 2, height: _knobRadius * 2,
              decoration: BoxDecoration(
                color: AppColors.primary.withOpacity(0.9),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
