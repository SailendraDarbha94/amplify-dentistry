package com.amplifydentistry.ampdent_mobile

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.InvalidKeyException
import java.security.MessageDigest
import java.security.ProviderException
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Where the vault's AES key lives: the Android Keystore in the app, a software key in tests. */
interface VaultKeys {
    /**
     * The key, or null when this install has none: never created, or lost or damaged for good (it
     * is then replaced on the next write). Throws when the key store cannot be reached right now.
     */
    fun existing(): SecretKey?

    /** Creates the key, replacing any earlier one. */
    fun create(): SecretKey
}

/** The vault could not be used right now. Nothing was read, written or deleted. */
class VaultUnavailableException(message: String, cause: Throwable? = null) :
    Exception(message, cause)

/**
 * The device vault: short secrets that must never leave this phone (the Supabase session, the PKCE
 * verifier of a sign-in in progress, the install nonce). Dart reaches it through the
 * `ampdent/device_vault` channel (lib/core/device_vault.dart, [DeviceVaultChannel]); the policy is
 * in apps/app_mobile/README.md, "Phone backups".
 *
 * Each entry is one file in [directory], under the app's no-backup folder, which Android's backup
 * and device-to-device transfer never copy, whatever the backup rules say. The file holds the value
 * AES-256-GCM encrypted under a key from [keys] (the Android Keystore, which never exports it),
 * with the entry's name as associated data, so a file renamed to another entry does not open.
 *
 * A file that does not open here reads as absent and is deleted: one copied from another phone or
 * install (its key stayed behind), a damaged one, or one sealed by a key the Keystore has since
 * invalidated. That is how Dart recognises a copied install (lib/core/install_check.dart). A
 * failure to reach the Keystore or the disk throws [VaultUnavailableException] and changes nothing.
 *
 * Uses only java.* and javax.*, so the JVM unit tests run it with a software key.
 */
class DeviceVault(private val directory: File, private val keys: VaultKeys) {
    /** The value stored under [name], or null when there is none or it cannot be opened here. */
    @Synchronized
    fun read(name: String): String? {
        val file = fileFor(name)
        if (!file.exists()) return null
        val key = existingKey() ?: return discard(file)
        val bytes = try {
            file.readBytes()
        } catch (e: IOException) {
            throw VaultUnavailableException("could not read a vault entry", e)
        }
        if (bytes.size < HEADER_SIZE + TAG_BYTES || bytes[0] != FORMAT_VERSION) {
            return discard(file)
        }
        return try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(
                Cipher.DECRYPT_MODE,
                key,
                GCMParameterSpec(TAG_BYTES * 8, bytes, 1, IV_BYTES),
            )
            cipher.updateAAD(associatedData(name))
            String(cipher.doFinal(bytes, HEADER_SIZE, bytes.size - HEADER_SIZE), Charsets.UTF_8)
        } catch (e: AEADBadTagException) {
            discard(file)
        } catch (e: InvalidKeyException) {
            // The key can no longer be used; nothing it sealed opens again.
            discard(file)
        } catch (e: GeneralSecurityException) {
            throw VaultUnavailableException("could not decrypt a vault entry", e)
        } catch (e: ProviderException) {
            throw VaultUnavailableException("the Keystore failed to decrypt", e)
        }
    }

    /** Stores [value] under [name], replacing any earlier value with one rename. */
    @Synchronized
    fun write(name: String, value: String) {
        val sealed = try {
            seal(existingKey() ?: newKey(), name, value)
        } catch (e: InvalidKeyException) {
            // The key can no longer be used (read discards what it sealed): replace it.
            try {
                seal(newKey(), name, value)
            } catch (again: InvalidKeyException) {
                throw VaultUnavailableException("a new vault key could not be used", again)
            }
        }
        val file = fileFor(name)
        val temporary = File(directory, "${file.name}.tmp")
        try {
            if (!directory.isDirectory && !directory.mkdirs()) {
                throw IOException("could not create the vault folder")
            }
            FileOutputStream(temporary).use { out ->
                out.write(sealed)
                out.fd.sync()
            }
            if (!temporary.renameTo(file)) throw IOException("could not replace a vault entry")
        } catch (e: IOException) {
            temporary.delete()
            throw VaultUnavailableException("could not write a vault entry", e)
        }
    }

    /** Removes [name]; succeeds when it is already absent. */
    @Synchronized
    fun delete(name: String) {
        val file = fileFor(name)
        if (file.exists() && !file.delete()) {
            throw VaultUnavailableException("could not delete a vault entry")
        }
    }

    /** The file of entry [name]: the SHA-256 of the name in hex, a safe file name for any name. */
    fun fileFor(name: String): File {
        require(name.isNotEmpty()) { "a vault entry needs a name" }
        val digest = MessageDigest.getInstance("SHA-256").digest(name.toByteArray(Charsets.UTF_8))
        return File(directory, digest.joinToString("") { "%02x".format(it) })
    }

    /** Encrypts [value] for entry [name]; an [InvalidKeyException] is left to the caller. */
    private fun seal(key: SecretKey, name: String, value: String): ByteArray = try {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        cipher.updateAAD(associatedData(name))
        val body = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val iv = cipher.iv
        if (iv == null || iv.size != IV_BYTES) {
            throw VaultUnavailableException("the cipher chose an unexpected IV")
        }
        byteArrayOf(FORMAT_VERSION) + iv + body
    } catch (e: InvalidKeyException) {
        throw e
    } catch (e: GeneralSecurityException) {
        throw VaultUnavailableException("could not encrypt a vault entry", e)
    } catch (e: ProviderException) {
        throw VaultUnavailableException("the Keystore failed to encrypt", e)
    }

    private fun existingKey(): SecretKey? = try {
        keys.existing()
    } catch (e: GeneralSecurityException) {
        throw VaultUnavailableException("could not load the vault key", e)
    } catch (e: IOException) {
        throw VaultUnavailableException("could not load the Keystore", e)
    } catch (e: ProviderException) {
        throw VaultUnavailableException("the Keystore failed", e)
    }

    private fun newKey(): SecretKey = try {
        keys.create()
    } catch (e: GeneralSecurityException) {
        throw VaultUnavailableException("could not create the vault key", e)
    } catch (e: ProviderException) {
        throw VaultUnavailableException("the Keystore could not create the vault key", e)
    }

    /** Deletes an entry that cannot be opened here and reports it as absent. */
    private fun discard(file: File): String? {
        file.delete()
        return null
    }

    private fun associatedData(name: String): ByteArray =
        "ampdent-vault:$FORMAT_VERSION:$name".toByteArray(Charsets.UTF_8)

    companion object {
        /** First byte of every entry file; a file starting with any other byte reads as absent. */
        const val FORMAT_VERSION: Byte = 1
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val IV_BYTES = 12
        private const val TAG_BYTES = 16
        private const val HEADER_SIZE = 1 + IV_BYTES
    }
}
