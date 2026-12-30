package com.amplifydentistry.ampdent_mobile

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// A FragmentActivity because the app lock's fingerprint prompt (the local_auth plugin, Android's
// BiometricPrompt) is shown from one; a plain FlutterActivity makes every prompt fail.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // The Keystore-sealed store behind the Supabase session and the install nonce
        // (DeviceVault.kt).
        DeviceVaultChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
        // The tone and vibration when dantAI's microphone turns itself off
        // (ListeningSignalChannel.kt).
        ListeningSignalChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
    }
}
