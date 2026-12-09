package com.stridelikeaboss.core.auth

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

// camelCase names: D8 refuses spaces in method names below API 30, and min SDK is 28.
@RunWith(AndroidJUnit4::class)
class KeystoreCipherTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val plaintext = "access-token and refresh-token".toByteArray()
    private val cipher = KeystoreCipher(TEST_ALIAS)
    private val storeFile = File(context.filesDir, "${TokenStore.FOLDER}/keystore-test.bin")

    @Before
    fun startClean() {
        deleteKey()
        storeFile.parentFile?.deleteRecursively()
    }

    @After
    fun cleanUp() {
        deleteKey()
        storeFile.parentFile?.deleteRecursively()
    }

    @Test
    fun encryptsAndDecryptsWithTheKeystoreKey() {
        val sealed = cipher.encrypt(plaintext)

        assertFalse(
            "the output is not the plaintext",
            sealed.toList().windowed(plaintext.size).contains(plaintext.toList())
        )
        assertArrayEquals(plaintext, cipher.decrypt(sealed))
        assertArrayEquals("another instance finds the same key", plaintext, KeystoreCipher(TEST_ALIAS).decrypt(sealed))
    }

    @Test
    fun theKeyIsAes256GcmForEncryptionOnlyAndNeedsNoUserAuthentication() {
        cipher.encrypt(plaintext)
        val key = keyStore().getKey(TEST_ALIAS, null) as SecretKey

        val info = SecretKeyFactory.getInstance(
            key.algorithm,
            "AndroidKeyStore"
        ).getKeySpec(key, KeyInfo::class.java) as KeyInfo

        assertEquals(KeyProperties.KEY_ALGORITHM_AES, key.algorithm)
        assertEquals(256, info.keySize)
        assertArrayEquals(arrayOf(KeyProperties.BLOCK_MODE_GCM), info.blockModes)
        assertArrayEquals(arrayOf(KeyProperties.ENCRYPTION_PADDING_NONE), info.encryptionPaddings)
        assertEquals(KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT, info.purposes)
        assertFalse("the tokens are readable while the phone is locked", info.isUserAuthenticationRequired)
    }

    @Test
    fun eachEncryptionUsesAFreshIv() {
        val one = cipher.encrypt(plaintext)
        val two = cipher.encrypt(plaintext)

        assertFalse(one.contentEquals(two))
    }

    @Test
    fun aChangedByteFailsToDecrypt() {
        val sealed = cipher.encrypt(plaintext)
        sealed[sealed.size - 1] = (sealed.last().toInt() xor 1).toByte()

        assertThrows(GeneralSecurityException::class.java) { cipher.decrypt(sealed) }
    }

    @Test
    fun aLostKeyFailsToDecryptAndIsNotReplaced() {
        val sealed = cipher.encrypt(plaintext)
        deleteKey()

        assertThrows(GeneralSecurityException::class.java) { cipher.decrypt(sealed) }
        assertFalse("decrypting makes no new key", keyStore().containsAlias(TEST_ALIAS))
    }

    @Test
    fun aStoreWhoseKeyIsLostReadsAsSignedOut() = runTest {
        val pair = TokenPair(accessToken = "access-token", refreshToken = "refresh-token")
        val writer = TokenStore(tokenDataStore(storeFile, cipher, backgroundScope))
        writer.save(pair)
        assertEquals(pair, writer.read())
        val sealed = storeFile.readBytes()
        assertFalse(String(sealed, Charsets.ISO_8859_1).contains(pair.refreshToken))
        deleteKey()

        val restored = File(storeFile.parentFile, "restored.bin").apply { writeBytes(sealed) }
        val reader = TokenStore(tokenDataStore(restored, cipher, backgroundScope))

        assertNull(reader.read())
        assertEquals("the restored file is cleared", 0L, restored.length())
    }

    @Test
    fun aTruncatedStoreFailsForGoodAndIsCleared() = runTest {
        cipher.encrypt(plaintext)
        val truncated = ByteArray(10)
        assertThrows(GeneralSecurityException::class.java) { cipher.decrypt(truncated) }

        storeFile.parentFile!!.mkdirs()
        storeFile.writeBytes(truncated)
        val store = TokenStore(tokenDataStore(storeFile, cipher, backgroundScope))

        assertNull(store.read())
        assertEquals("the truncated file is cleared", 0L, storeFile.length())
    }

    @Test
    fun anUnusableKeyIsReplacedWhenEncrypting() {
        KeyGenerator
            .getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply {
                init(
                    KeyGenParameterSpec
                        .Builder(TEST_ALIAS, KeyProperties.PURPOSE_DECRYPT)
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .build()
                )
            }.generateKey()

        val sealed = cipher.encrypt(plaintext)

        assertArrayEquals(plaintext, cipher.decrypt(sealed))
    }

    @Test
    fun theAppsStoreKeepsOnlyCiphertextInTheExcludedFolder() = runTest {
        val pair = TokenPair(accessToken = "access-token", refreshToken = "refresh-token")
        val store = TokenStore.create(context)

        store.save(pair)

        assertEquals(pair, store.read())
        val file = File(context.filesDir, "${TokenStore.FOLDER}/${TokenStore.FILE_NAME}")
        assertTrue("the pair is in files/auth/", file.length() > 0)
        assertFalse(String(file.readBytes(), Charsets.ISO_8859_1).contains(pair.refreshToken))
        assertTrue("under the app's Keystore key", keyStore().containsAlias(KeystoreCipher.KEY_ALIAS))
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun deleteKey() {
        keyStore().deleteEntry(TEST_ALIAS)
        keyStore().deleteEntry(KeystoreCipher.KEY_ALIAS)
    }

    private companion object {
        const val TEST_ALIAS = "stride_token_key_test"
    }
}
