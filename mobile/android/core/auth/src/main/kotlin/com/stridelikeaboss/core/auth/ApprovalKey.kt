package com.stridelikeaboss.core.auth

import java.math.BigInteger
import java.security.spec.ECPoint
import java.util.Base64

/**
 * The device's approval key as the server knows it: the public half only. The
 * private half never leaves the Android Keystore.
 */
public class ApprovalKey(
    /** The uncompressed P-256 point (0x04, X, Y) as unpadded base64url, 87 characters. */
    public val publicKey: String
) {
    override fun toString(): String = "ApprovalKey(redacted)"
}

/** Makes the device's approval key at sign-in, before the browser opens. */
public fun interface ApprovalKeyMaker {
    /**
     * Makes a new key, replacing an earlier sign-in's. Fails with a
     * [SignInException]: [SignInError.SCREEN_LOCK_NOT_SET] on a device with no
     * screen lock, [SignInError.BIOMETRIC_NOT_SET] on Android 9 or 10 with no
     * fingerprint or face set up, [SignInError.FAILED] when the Keystore
     * refuses.
     */
    public suspend fun makeKey(): ApprovalKey
}

/** The encoding of the approval public key the token exchange sends. */
internal object ApprovalPublicKey {
    private const val COORDINATE_BYTES = 32
    private const val UNCOMPRESSED: Byte = 0x04

    fun encode(point: ECPoint): String {
        val bytes = byteArrayOf(UNCOMPRESSED) + coordinate(point.affineX) + coordinate(point.affineY)
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    }

    /**
     * The coordinate as 32 big-endian bytes: `BigInteger` gives a 33rd sign
     * byte when the top bit is set, and fewer than 32 for a small value.
     */
    private fun coordinate(value: BigInteger): ByteArray {
        val raw = value.toByteArray()
        val unsigned = if (raw.size > COORDINATE_BYTES) raw.copyOfRange(raw.size - COORDINATE_BYTES, raw.size) else raw
        return ByteArray(COORDINATE_BYTES - unsigned.size) + unsigned
    }
}
