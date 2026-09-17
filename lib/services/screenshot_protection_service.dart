import 'package:flutter/foundation.dart' show debugPrint, kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  SCREENSHOT PROTECTION
//
//  Android: genuinely blocks screenshots/screen-recording (FLAG_SECURE) —
//  the OS itself refuses to capture anything, rendering black instead.
//  This is real prevention, not a UI trick.
//
//  iOS: Apple provides no API to block the system screenshot action at
//  all — enable()/disable() are no-ops there. What IS available is
//  DETECTION: the OS tells the app the instant a screenshot was taken,
//  after the fact, via onScreenshotDetected. That's a genuine platform
//  ceiling, not a gap in this implementation — stated here plainly
//  rather than pretending iOS behaves the same as Android.
// ═══════════════════════════════════════════════════════════════════════════

class ScreenshotProtectionService {
  ScreenshotProtectionService._();

  static const _channel = MethodChannel('com.cropeye.app/screenshot_protection');
  static void Function()? onScreenshotDetected;
  static bool _listenerAttached = false;

  static bool get _supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static void _ensureListener() {
    if (_listenerAttached || !_supported) return;
    _listenerAttached = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'screenshotDetected') {
        onScreenshotDetected?.call();
      }
    });
  }

  /// Turns on screenshot blocking (real on Android, no-op on iOS) and
  /// starts listening for iOS's after-the-fact detection callback.
  static Future<void> enable() async {
    if (!_supported) return;
    _ensureListener();
    try {
      await _channel.invokeMethod('enable');
    } catch (e) {
      debugPrint('[ScreenshotProtection] enable failed: $e');
    }
  }

  /// Turns screenshot blocking back off — always call this once the
  /// protected content is no longer showing (e.g. in dispose()), so the
  /// rest of the app isn't left unable to be screenshotted.
  static Future<void> disable() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod('disable');
    } catch (e) {
      debugPrint('[ScreenshotProtection] disable failed: $e');
    }
  }
}
