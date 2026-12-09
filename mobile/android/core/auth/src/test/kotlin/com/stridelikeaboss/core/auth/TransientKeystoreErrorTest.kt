package com.stridelikeaboss.core.auth

import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.security.ProviderException
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.util.ReflectionHelpers

/**
 * The Android 13 check that keeps the tokens through a Keystore refusal that
 * may pass. Robolectric runs the real android.security.KeyStoreException,
 * whose constructor is hidden from the SDK.
 */
@RunWith(AndroidJUnit4::class)
class TransientKeystoreErrorTest {
    private val sdk = Build.VERSION.SDK_INT

    @After
    fun restoreSdk() {
        ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", sdk)
    }

    @Test
    fun `a busy Keystore may pass on Android 13 and later`() {
        assertTrue(isTransientKeystoreError(refusal(SECURE_HW_BUSY)))
    }

    @Test
    fun `a missing key does not pass`() {
        assertFalse(isTransientKeystoreError(refusal(KEY_NOT_FOUND)))
    }

    @Test
    fun `a cause that is not a Keystore refusal does not pass`() {
        assertFalse(isTransientKeystoreError(ProviderException("busy")))
    }

    @Test
    fun `before Android 13 no refusal passes`() {
        val busy = refusal(SECURE_HW_BUSY)
        ReflectionHelpers.setStaticField(Build.VERSION::class.java, "SDK_INT", Build.VERSION_CODES.S_V2)

        assertFalse(isTransientKeystoreError(busy))
    }

    private fun refusal(code: Int): Throwable = android.security.KeyStoreException::class.java
        .getDeclaredConstructor(Int::class.javaPrimitiveType, String::class.java)
        .newInstance(code, "refused")

    private companion object {
        // Keystore's ResponseCode and KeyMint's ErrorCode, which the SDK hides.
        const val KEY_NOT_FOUND = 7
        const val SECURE_HW_BUSY = -48
    }
}
