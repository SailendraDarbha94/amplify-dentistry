package com.amplifydentistry.ampdent_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // The Keystore-sealed store behind the Supabase session and the install nonce
        // (DeviceVault.kt).
        DeviceVaultChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
    }
}
