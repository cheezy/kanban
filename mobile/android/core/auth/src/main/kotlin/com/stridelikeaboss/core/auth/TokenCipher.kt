package com.stridelikeaboss.core.auth

import java.io.IOException
import java.security.GeneralSecurityException

/**
 * Encrypts the token store's bytes. [KeystoreCipher] is the real one; the JVM
 * tests use a fake, since the Android Keystore runs only on a device.
 *
 * The two failures mean different things to the store: a
 * [GeneralSecurityException] is for good (bytes that don't decrypt, a key that
 * is gone), so a failed decrypt clears the store and a failed encrypt fails
 * the write and keeps the stored pair; an [IOException] is the Keystore
 * refusing for now, so the stored bytes stay and the next call tries again.
 */
internal interface TokenCipher {
    @Throws(GeneralSecurityException::class, IOException::class)
    fun encrypt(plaintext: ByteArray): ByteArray

    @Throws(GeneralSecurityException::class, IOException::class)
    fun decrypt(ciphertext: ByteArray): ByteArray
}
