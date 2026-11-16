package com.amplifydentistry.ampdent_mobile

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.security.KeyStore
import java.security.UnrecoverableKeyException
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/**
 * The vault's AES-256 key in the Android Keystore. It is not bound to the lock screen or to user
 * authentication, because sync must read the session while the phone is locked, and the Keystore
 * never exports it, so it never reaches another phone. It is deleted with the app.
 */
class KeystoreVaultKeys(private val alias: String = ALIAS) : VaultKeys {
    override fun existing(): SecretKey? {
        val store = KeyStore.getInstance(PROVIDER).apply { load(null) }
        return try {
            store.getKey(alias, null) as? SecretKey
        } catch (e: UnrecoverableKeyException) {
            null
        }
    }

    override fun create(): SecretKey {
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER)
        generator.init(
            KeyGenParameterSpec.Builder(
                alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    companion object {
        /** Keystore alias of the vault key. */
        const val ALIAS = "ampdent-device-vault"
        private const val PROVIDER = "AndroidKeyStore"
    }
}

/**
 * Answers `ampdent/device_vault` (lib/core/device_vault.dart) on a background task queue: `read`,
 * `write` and `delete`, each with a `key` (and `write` a `value`). Errors carry a code
 * (`unavailable`, `failed`, `bad-args`) and never a stored value.
 */
object DeviceVaultChannel {
    /** Channel name; must equal `deviceVaultChannel` in Dart. */
    const val NAME = "ampdent/device_vault"

    /** Folder of the vault files inside the app's no-backup folder. */
    const val FOLDER = "ampdent-vault"

    private const val TAG = "DeviceVault"

    private var instance: DeviceVault? = null

    /** The process's one vault, so every engine shares its lock. */
    @Synchronized
    fun vault(context: Context): DeviceVault = instance ?: DeviceVault(
        File(context.applicationContext.noBackupFilesDir, FOLDER),
        KeystoreVaultKeys(),
    ).also { instance = it }

    /** Registers the handler on [messenger]; called from MainActivity.configureFlutterEngine. */
    fun register(messenger: BinaryMessenger, context: Context) {
        val vault = vault(context)
        MethodChannel(messenger, NAME, StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue())
            .setMethodCallHandler { call, result -> handle(vault, call, result) }
    }

    /** Runs one call against [vault]. */
    fun handle(vault: DeviceVault, call: MethodCall, result: MethodChannel.Result) {
        val key = call.argument<String>("key")
        if (key.isNullOrEmpty()) {
            result.error("bad-args", "a non-empty key is required", null)
            return
        }
        try {
            when (call.method) {
                "read" -> result.success(vault.read(key))
                "write" -> {
                    val value = call.argument<String>("value")
                    if (value == null) {
                        result.error("bad-args", "write needs a value", null)
                        return
                    }
                    vault.write(key, value)
                    result.success(null)
                }
                "delete" -> {
                    vault.delete(key)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: VaultUnavailableException) {
            Log.w(TAG, "${call.method} unavailable: ${e.message} (${e.cause?.javaClass?.simpleName})")
            result.error("unavailable", e.message, null)
        } catch (e: Exception) {
            Log.e(TAG, "${call.method} failed: ${e.javaClass.simpleName}")
            result.error("failed", e.javaClass.simpleName, null)
        }
    }
}
