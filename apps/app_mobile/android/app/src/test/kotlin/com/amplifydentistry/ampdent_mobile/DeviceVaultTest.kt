package com.amplifydentistry.ampdent_mobile

import java.io.File
import java.security.KeyStoreException
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.SecretKeySpec
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * The vault's file format and failure handling, on the JVM with a software AES key standing in for
 * the Android Keystore (DeviceVault.kt). Run: `flutter build apk --config-only` (writes the Gradle
 * wrapper), then `./gradlew :app:testDebugUnitTest` and `./gradlew --stop` in android/.
 */
class DeviceVaultTest {
    @get:Rule
    val folder = TemporaryFolder()

    /** A software key; [unreachable] makes it behave like a Keystore that cannot be loaded. */
    private class SoftwareKeys : VaultKeys {
        var key: SecretKey? = null
        var unreachable = false

        override fun existing(): SecretKey? {
            if (unreachable) throw KeyStoreException("Keystore not ready")
            return key
        }

        override fun create(): SecretKey =
            KeyGenerator.getInstance("AES").apply { init(256) }.generateKey().also { key = it }
    }

    private val directory get() = File(folder.root, "ampdent-vault")

    private fun vault(keys: VaultKeys = SoftwareKeys()) = DeviceVault(directory, keys)

    @Test
    fun readsBackWhatItWrote() {
        val vault = vault()
        vault.write("sb-ref-auth-token", "{\"refresh_token\":\"r\"}")
        assertEquals("{\"refresh_token\":\"r\"}", vault.read("sb-ref-auth-token"))
    }

    @Test
    fun aMissingEntryReadsAsNull() {
        assertNull(vault().read("install-nonce"))
    }

    @Test
    fun aWriteReplacesTheValue() {
        val vault = vault()
        vault.write("install-nonce", "first")
        vault.write("install-nonce", "second")
        assertEquals("second", vault.read("install-nonce"))
        assertEquals(1, directory.listFiles()!!.size)
    }

    @Test
    fun anEmptyValueRoundTrips() {
        val vault = vault()
        vault.write("k", "")
        assertEquals("", vault.read("k"))
    }

    @Test
    fun deleteRemovesTheEntryAndIsIdempotent() {
        val vault = vault()
        vault.write("install-nonce", "n")
        vault.delete("install-nonce")
        vault.delete("install-nonce")
        assertNull(vault.read("install-nonce"))
        assertFalse(vault.fileFor("install-nonce").exists())
    }

    @Test
    fun entriesAreSeparate() {
        val vault = vault()
        vault.write("a", "1")
        vault.write("b", "2")
        vault.delete("a")
        assertNull(vault.read("a"))
        assertEquals("2", vault.read("b"))
    }

    @Test
    fun theFileHoldsNeitherTheValueNorTheName() {
        val vault = vault()
        vault.write("sb-ref-auth-token", "refresh-token-value")
        val file = vault.fileFor("sb-ref-auth-token")
        val text = String(file.readBytes(), Charsets.ISO_8859_1)
        assertFalse(text.contains("refresh-token-value"))
        assertFalse(file.name.contains("auth"))
        assertTrue(file.name.matches(Regex("[0-9a-f]{64}")))
        assertEquals(DeviceVault.FORMAT_VERSION, file.readBytes()[0])
    }

    @Test
    fun noTemporaryFileIsLeftBehind() {
        val vault = vault()
        vault.write("a", "1")
        vault.write("a", "2")
        assertEquals(listOf(vault.fileFor("a").name), directory.list()!!.toList())
    }

    @Test
    fun anEntryCopiedFromAnotherPhoneReadsAsAbsentAndIsDeleted() {
        vault().write("install-nonce", "from-the-old-phone")
        // This phone has a vault key of its own, which did not seal the copied file.
        val here = vault(SoftwareKeys().also { it.create() })

        assertNull(here.read("install-nonce"))
        assertFalse(here.fileFor("install-nonce").exists())
    }

    @Test
    fun withoutAKeyEveryEntryReadsAsAbsentUntilTheNextWrite() {
        val keys = SoftwareKeys()
        val vault = vault(keys)
        vault.write("install-nonce", "n")
        keys.key = null

        assertNull(vault.read("install-nonce"))
        assertFalse(vault.fileFor("install-nonce").exists())

        vault.write("install-nonce", "fresh")
        assertEquals("fresh", vault.read("install-nonce"))
    }

    @Test
    fun anEntryRenamedToAnotherNameDoesNotOpen() {
        val vault = vault()
        vault.write("a", "secret")
        vault.fileFor("a").copyTo(vault.fileFor("b"))

        assertNull(vault.read("b"))
        assertEquals("secret", vault.read("a"))
    }

    @Test
    fun aDamagedEntryReadsAsAbsent() {
        val vault = vault()
        vault.write("a", "secret")
        val file = vault.fileFor("a")
        val bytes = file.readBytes()
        bytes[bytes.size - 1] = (bytes[bytes.size - 1].toInt() xor 1).toByte()
        file.writeBytes(bytes)
        assertNull(vault.read("a"))

        vault.write("b", "secret")
        vault.fileFor("b").writeBytes(byteArrayOf(DeviceVault.FORMAT_VERSION, 0, 0))
        assertNull(vault.read("b"))

        vault.write("c", "secret")
        val other = vault.fileFor("c").readBytes().also { it[0] = 9 }
        vault.fileFor("c").writeBytes(other)
        assertNull(vault.read("c"))
    }

    @Test
    fun anUnreachableKeyStoreThrowsAndKeepsTheEntry() {
        val keys = SoftwareKeys()
        val vault = vault(keys)
        vault.write("install-nonce", "n")
        val before = vault.fileFor("install-nonce").readBytes()
        keys.unreachable = true

        assertUnavailable { vault.read("install-nonce") }
        assertUnavailable { vault.write("install-nonce", "other") }
        assertArrayEquals(before, vault.fileFor("install-nonce").readBytes())

        keys.unreachable = false
        assertEquals("n", vault.read("install-nonce"))
    }

    @Test
    fun aKeyThatCanNoLongerBeUsedIsReplacedOnTheNextWrite() {
        val keys = SoftwareKeys()
        val vault = vault(keys)
        vault.write("install-nonce", "n")
        // A cipher refuses this key with InvalidKeyException, as the Keystore does for an
        // invalidated one.
        keys.key = SecretKeySpec(ByteArray(8), "DES")

        assertNull(vault.read("install-nonce"))

        vault.write("install-nonce", "fresh")
        assertEquals("AES", keys.key!!.algorithm)
        assertEquals("fresh", vault.read("install-nonce"))
    }

    @Test
    fun anEmptyNameIsRejected() {
        try {
            vault().fileFor("")
            fail("expected an IllegalArgumentException")
        } catch (expected: IllegalArgumentException) {
        }
    }

    private fun assertUnavailable(block: () -> Unit) {
        try {
            block()
            fail("expected a VaultUnavailableException")
        } catch (expected: VaultUnavailableException) {
        }
    }
}
