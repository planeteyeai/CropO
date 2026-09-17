package com.cropeye.app

import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Toggles Android's real, OS-level screenshot/screen-recording block
    // (FLAG_SECURE) — this is the one platform where a screenshot can
    // genuinely be prevented outright (the OS renders a black frame
    // instead of the real content), not just detected after the fact.
    // Window-level, not per-widget — Android has no finer-grained
    // control than "this whole Activity is secure right now", so the
    // Dart side toggles this on/off around the specific screen showing
    // a timed preview rather than leaving it on permanently.
    private val CHANNEL = "com.cropeye.app/screenshot_protection"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "enable" -> {
                    runOnUiThread {
                        window.setFlags(
                            WindowManager.LayoutParams.FLAG_SECURE,
                            WindowManager.LayoutParams.FLAG_SECURE
                        )
                    }
                    result.success(null)
                }
                "disable" -> {
                    runOnUiThread {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
