package com.stridelikeaboss.core.auth

import android.os.Build
import android.security.keystore.KeyProperties
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.security.spec.ECGenParameterSpec
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ApprovalKeySpecTest {
    @Test
    fun `the key signs only, on P-256 with SHA-256, under the one alias`() {
        val spec = ApprovalKeySpec.of(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)

        assertEquals("stride.approval", spec.keystoreAlias)
        assertEquals(KeyProperties.PURPOSE_SIGN, spec.purposes)
        assertArrayEquals(arrayOf(KeyProperties.DIGEST_SHA256), spec.digests)
        assertEquals("secp256r1", (spec.algorithmParameterSpec as ECGenParameterSpec).name)
    }

    @Test
    fun `the key needs the person and asks Android to invalidate it on a new biometric enrolment`() {
        val spec = ApprovalKeySpec.of(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)

        assertTrue(spec.isUserAuthenticationRequired)
        assertTrue(spec.isInvalidatedByBiometricEnrollment)
    }

    @Test
    fun `from Android 11 every use asks for a strong biometric or the screen lock`() {
        val spec = ApprovalKeySpec.of(Build.VERSION_CODES.R)

        assertEquals(0, spec.userAuthenticationValidityDurationSeconds)
        assertEquals(
            KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL,
            spec.userAuthenticationType
        )
    }

    @Test
    fun `on Android 10 every use asks for a strong biometric, with no time window`() {
        val spec = ApprovalKeySpec.of(Build.VERSION_CODES.Q)

        assertTrue(spec.isUserAuthenticationRequired)
        assertEquals(0, spec.userAuthenticationValidityDurationSeconds)
        assertEquals(KeyProperties.AUTH_BIOMETRIC_STRONG, spec.userAuthenticationType)
    }
}
