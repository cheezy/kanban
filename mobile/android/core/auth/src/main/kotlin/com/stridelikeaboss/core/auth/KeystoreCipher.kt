package com.stridelikeaboss.core.auth

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.KeyStoreException
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * AES-256-GCM under a key that lives in the Android Keystore and never leaves
 * it. The key needs no user authentication (design §9.3), so the tokens can
 * be read while the phone is locked; only the approval key asks for a
 * biometric. Each encryption has a fresh IV from the Keystore, stored in front
 * of the ciphertext.
 *
 * Failures follow [TokenCipher], sorted by [keystoreCall]: bytes that don't
 * decrypt and a lost key are a [GeneralSecurityException]; a Keystore error
 * that may pass, a failed load included, is a [java.io.IOException].
 */
internal class KeystoreCipher(private val alias: String = KEY_ALIAS) : TokenCipher {
    override fun encrypt(plaintext: ByteArray): ByteArray = keystoreCall(::isTransientKeystoreError) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        initForEncryption(cipher)
        val iv = cipher.iv
        if (iv.size != IV_BYTES) throw GeneralSecurityException("The Keystore gave an IV of ${iv.size} bytes")
        iv + cipher.doFinal(plaintext)
    }

    override fun decrypt(ciphertext: ByteArray): ByteArray = keystoreCall(::isTransientKeystoreError) {
        // Checked here because GCMParameterSpec would throw IllegalArgumentException,
        // which reads as "not now" and would keep a truncated file forever.
        if (ciphertext.size < IV_BYTES + TAG_BITS / Byte.SIZE_BITS) throw AEADBadTagException("Too short to decrypt")
        // A missing key is never replaced here: a restored store without its key is cleared, not re-keyed.
        val key = existingKey() ?: throw KeyStoreException("The token key is gone")
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, ciphertext, 0, IV_BYTES))
        cipher.doFinal(ciphertext, IV_BYTES, ciphertext.size - IV_BYTES)
    }

    // A key the Keystore can no longer use (damaged, or made for another
    // purpose) is replaced once. What it sealed is unreadable anyway, and
    // without a new key no pair could be saved again until a reinstall. A
    // refusal that may pass keeps the key.
    private fun initForEncryption(cipher: Cipher) {
        try {
            cipher.init(Cipher.ENCRYPT_MODE, existingKey() ?: newKey())
        } catch (e: GeneralSecurityException) {
            if (!replacesKey(e, ::isTransientKeystoreError)) throw e
            cipher.init(Cipher.ENCRYPT_MODE, replacedKey())
        }
    }

    @Synchronized
    private fun replacedKey(): SecretKey {
        keyStore().deleteEntry(alias)
        return newKey()
    }

    private fun keyStore(): KeyStore = loadKeyStore { KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) } }

    private fun existingKey(): SecretKey? = keyStore().getKey(alias, null) as? SecretKey

    @Synchronized
    private fun newKey(): SecretKey = existingKey() ?: KeyGenerator
        .getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        .apply {
            init(
                KeyGenParameterSpec
                    .Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(KEY_BITS)
                    .build()
            )
        }.generateKey()

    internal companion object {
        const val KEY_ALIAS = "stride_token_key"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val KEY_BITS = 256
        private const val IV_BYTES = 12
        private const val TAG_BITS = 128
    }
}

/** Android 13 and later say whether a Keystore refusal may pass; older releases don't. */
internal fun isTransientKeystoreError(cause: Throwable): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
        cause is android.security.KeyStoreException &&
        cause.isTransientFailure
