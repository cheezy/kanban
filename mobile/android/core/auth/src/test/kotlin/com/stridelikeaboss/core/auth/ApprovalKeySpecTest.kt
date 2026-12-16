package com.stridelikeaboss.core.auth

import android.content.pm.PackageManager
import android.os.Build
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.math.BigInteger
import java.security.ProviderException
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECPoint
import kotlinx.coroutines.test.StandardTestDispatcher
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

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

    @Test
    fun `a StrongBox key still asks for a strong biometric or the screen lock at every use`() {
        val spec = ApprovalKeySpec.of(Build.VERSION_CODES.R, strongBox = true)

        assertTrue(spec.isStrongBoxBacked)
        assertTrue(spec.isUserAuthenticationRequired)
        assertEquals(0, spec.userAuthenticationValidityDurationSeconds)
        assertEquals(
            KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL,
            spec.userAuthenticationType
        )
    }

    @Test
    fun `a key spec asks for no StrongBox unless told to`() {
        assertFalse(ApprovalKeySpec.of(Build.VERSION_CODES.R).isStrongBoxBacked)
    }

    @Test
    fun `a device with StrongBox makes the key there`() {
        val asked = mutableListOf<Boolean>()

        val point = inStrongBoxIfAny(hasStrongBox = true) { strongBox ->
            asked += strongBox
            POINT
        }

        assertEquals(listOf(true), asked)
        assertEquals(POINT, point)
    }

    @Test
    fun `a StrongBox with no room for the key makes it outside StrongBox`() {
        val asked = mutableListOf<Boolean>()

        val point =
            try {
                inStrongBoxIfAny(hasStrongBox = true) { strongBox ->
                    asked += strongBox
                    if (strongBox) throw StrongBoxUnavailableException()
                    POINT
                }
            } catch (unavailable: StrongBoxUnavailableException) {
                throw AssertionError("StrongBox's refusal reached the caller", unavailable)
            }

        assertEquals(listOf(true, false), asked)
        assertEquals(POINT, point)
    }

    @Test
    fun `a device without StrongBox never asks for it`() {
        val asked = mutableListOf<Boolean>()

        inStrongBoxIfAny(hasStrongBox = false) { strongBox ->
            asked += strongBox
            POINT
        }

        assertEquals(listOf(false), asked)
    }

    @Test
    fun `another Keystore refusal in StrongBox is not tried again outside it`() {
        val asked = mutableListOf<Boolean>()

        assertThrows(ProviderException::class.java) {
            inStrongBoxIfAny(hasStrongBox = true) { strongBox ->
                asked += strongBox
                throw ProviderException("refused")
            }
        }

        assertEquals(listOf(true), asked)
    }

    @Test
    fun `the app's key maker asks for StrongBox when the device has it`() {
        shadowOf(application.packageManager).setSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE, true)

        assertTrue(strongBoxAsked())
    }

    @Test
    fun `the app's key maker asks for no StrongBox when the device has none`() {
        shadowOf(application.packageManager).setSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE, false)

        assertFalse(strongBoxAsked())
    }

    private val application get() = RuntimeEnvironment.getApplication()

    private fun strongBoxAsked(): Boolean {
        val maker = KeystoreApprovalKeyMaker(application, StandardTestDispatcher())
        return (maker.generator as KeystoreKeyGenerator).hasStrongBox
    }

    private companion object {
        val POINT = ECPoint(BigInteger.ONE, BigInteger.TWO)
    }
}
