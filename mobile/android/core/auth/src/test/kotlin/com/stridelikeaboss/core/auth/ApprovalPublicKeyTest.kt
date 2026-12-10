package com.stridelikeaboss.core.auth

import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECPoint
import java.util.Base64
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ApprovalPublicKeyTest {
    private fun decoded(point: ECPoint): ByteArray = Base64.getUrlDecoder().decode(ApprovalPublicKey.encode(point))

    @Test
    fun `a P-256 key is the uncompressed point in unpadded base64url, 87 characters`() {
        val pairs = KeyPairGenerator.getInstance("EC")
        pairs.initialize(ECGenParameterSpec("secp256r1"))
        val point = (pairs.generateKeyPair().public as ECPublicKey).w

        val encoded = ApprovalPublicKey.encode(point)

        assertEquals(87, encoded.length)
        assertTrue("no padding and no character outside base64url", Regex("[A-Za-z0-9_-]+").matches(encoded))
        val bytes = Base64.getUrlDecoder().decode(encoded)
        assertEquals(0x04.toByte(), bytes[0])
        assertEquals(point.affineX, BigInteger(1, bytes.copyOfRange(1, 33)))
        assertEquals(point.affineY, BigInteger(1, bytes.copyOfRange(33, 65)))
    }

    @Test
    fun `a small coordinate is padded to 32 bytes`() {
        val bytes = decoded(ECPoint(BigInteger.ONE, BigInteger.TWO))

        assertEquals(65, bytes.size)
        assertArrayEquals(ByteArray(31) + 1, bytes.copyOfRange(1, 33))
        assertArrayEquals(ByteArray(31) + 2, bytes.copyOfRange(33, 65))
    }

    @Test
    fun `a coordinate with its top bit set loses BigInteger's sign byte`() {
        val high = BigInteger(1, ByteArray(32) { 0xFF.toByte() })

        val bytes = decoded(ECPoint(high, high))

        assertEquals(65, bytes.size)
        assertArrayEquals(ByteArray(32) { 0xFF.toByte() }, bytes.copyOfRange(1, 33))
        assertArrayEquals(ByteArray(32) { 0xFF.toByte() }, bytes.copyOfRange(33, 65))
    }
}
