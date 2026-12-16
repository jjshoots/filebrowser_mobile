package com.filebrowser_quantum_mobile

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// FlutterFragmentActivity is required by local_auth for the biometric prompt.
class MainActivity : FlutterFragmentActivity() {
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus) return

        // Keep the current resolution and let Android apply power and display limits.
        val display = window.decorView.display ?: return
        val current = display.mode
        val rate = display.supportedModes
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .maxOfOrNull { it.refreshRate } ?: return
        val params = window.attributes
        if (params.preferredRefreshRate != rate) {
            params.preferredRefreshRate = rate
            window.attributes = params
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // super registers the generated plugins; skipping it loses them all.
        super.configureFlutterEngine(flutterEngine)
        LocalTreeChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
    }
}
