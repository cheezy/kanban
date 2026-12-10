package com.stridelikeaboss.core.auth

import android.app.KeyguardManager
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.os.Build
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowBiometricManager

@RunWith(AndroidJUnit4::class)
class SystemDeviceSecurityTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val security = SystemDeviceSecurity(context)
    private val keyguard = shadowOf(context.getSystemService(KeyguardManager::class.java))
    private val biometrics: ShadowBiometricManager =
        Shadow.extract(context.getSystemService(BiometricManager::class.java))

    @Test
    fun `a PIN, pattern or password is a screen lock`() {
        keyguard.setIsDeviceSecure(true)

        assertTrue(security.hasScreenLock())
    }

    @Test
    fun `a device with none has no screen lock`() {
        keyguard.setIsDeviceSecure(false)

        assertFalse(security.hasScreenLock())
    }

    @Test
    fun `an enrolled strong biometric is what the device approves with`() {
        biometrics.setAuthenticatorType(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        biometrics.setCanAuthenticate(true)

        assertEquals(ApprovalUnlock.BIOMETRIC, security.approvalUnlock())
    }

    @Test
    fun `from Android 11 a device with no biometric approves with its screen lock`() {
        biometrics.setCanAuthenticate(false)

        assertEquals(
            ApprovalUnlock.DEVICE_CREDENTIAL,
            SystemDeviceSecurity(context, Build.VERSION_CODES.R).approvalUnlock()
        )
    }

    @Test
    fun `on Android 10 a device with no biometric cannot approve until one is added`() {
        biometrics.setCanAuthenticate(false)

        assertEquals(
            ApprovalUnlock.BIOMETRIC_MISSING,
            SystemDeviceSecurity(context, Build.VERSION_CODES.Q).approvalUnlock()
        )
    }

    @Test
    fun `on Android 10 an enrolled strong biometric is what the device approves with`() {
        biometrics.setAuthenticatorType(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        biometrics.setCanAuthenticate(true)

        assertEquals(ApprovalUnlock.BIOMETRIC, SystemDeviceSecurity(context, Build.VERSION_CODES.Q).approvalUnlock())
    }
}
