package com.filebrowser_quantum_mobile

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// FlutterFragmentActivity is required by local_auth for the biometric prompt.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // super registers the generated plugins; skipping it loses them all.
        super.configureFlutterEngine(flutterEngine)
        LocalTreeChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
    }
}
