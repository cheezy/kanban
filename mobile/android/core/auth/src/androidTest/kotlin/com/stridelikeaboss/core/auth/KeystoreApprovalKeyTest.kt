package com.stridelikeaboss.core.auth

import android.app.KeyguardManager
import android.content.Context
import android.os.ParcelFileDescriptor
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.security.KeyFactory
import java.security.KeyStore
import java.security.PrivateKey
import java.security.interfaces.ECPublicKey
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeFalse
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The approval key in the device's own Keystore. The Keystore makes a key
 * that needs the person only on a device with a screen lock, so each test
 * that makes one sets a PIN first, and every test leaves the device with none.
 */
// camelCase names: D8 refuses spaces in method names below API 30, and min SDK is 28.
@RunWith(AndroidJUnit4::class)
class KeystoreApprovalKeyTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private var pinSet = false

    @Before
    fun startWithNoScreenLockAndNoKey() {
        // A device that came with a screen lock is someone's own: the tests would have to remove it.
        assumeFalse(context.getSystemService(KeyguardManager::class.java).isDeviceSecure)
        deleteKey()
    }

    @After
    fun leaveNoScreenLockAndNoKey() {
        deleteKey()
        if (pinSet) shell("locksettings clear --old $PIN")
    }

    private fun setPin() {
        shell("locksettings set-pin $PIN")
        pinSet = true
    }

    private fun shell(command: String): String {
        val output = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)
        return ParcelFileDescriptor.AutoCloseInputStream(output).use { it.readBytes().decodeToString() }
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(ApprovalKeySpec.PROVIDER).apply { load(null) }

    private fun deleteKey() {
        keyStore().deleteEntry(ApprovalKeySpec.ALIAS)
    }

    @Test
    fun theKeyIsP256ForSigningOnlyAndNeedsThePersonAtEveryUse() = runTest {
        setPin()

        KeystoreApprovalKeyMaker(context, StandardTestDispatcher(testScheduler)).makeKey()

        val key = keyStore().getKey(ApprovalKeySpec.ALIAS, null) as PrivateKey
        val info = KeyFactory.getInstance(key.algorithm, ApprovalKeySpec.PROVIDER).getKeySpec(key, KeyInfo::class.java)
        assertEquals(KeyProperties.KEY_ALGORITHM_EC, key.algorithm)
        assertEquals(256, info.keySize)
        assertEquals(KeyProperties.PURPOSE_SIGN, info.purposes)
        assertArrayEquals(arrayOf(KeyProperties.DIGEST_SHA256), info.digests)
        assertTrue("the key needs the person", info.isUserAuthenticationRequired)
        assertEquals("at every use", 0, info.userAuthenticationValidityDurationSeconds)
        assertEquals(
            KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL,
            info.userAuthenticationType
        )
        assertEquals("the private half cannot be exported", null, key.encoded)
    }

    @Test
    fun thePublicKeySentIsTheStoredKeysPoint() = runTest {
        setPin()

        val sent = KeystoreApprovalKeyMaker(context, StandardTestDispatcher(testScheduler)).makeKey().publicKey

        val stored = keyStore().getCertificate(ApprovalKeySpec.ALIAS).publicKey as ECPublicKey
        assertEquals(87, sent.length)
        assertEquals(ApprovalPublicKey.encode(stored.w), sent)
    }

    @Test
    fun aNewSignInReplacesTheKey() = runTest {
        setPin()
        val maker = KeystoreApprovalKeyMaker(context, StandardTestDispatcher(testScheduler))

        val first = maker.makeKey().publicKey
        val second = maker.makeKey().publicKey

        val stored = keyStore().getCertificate(ApprovalKeySpec.ALIAS).publicKey as ECPublicKey
        assertFalse("each sign-in has its own key", first == second)
        assertEquals(ApprovalPublicKey.encode(stored.w), second)
    }

    @Test
    fun aDeviceWithNoScreenLockIsToldToSetOneAndGetsNoKey() = runTest {
        val error = try {
            KeystoreApprovalKeyMaker(context, StandardTestDispatcher(testScheduler)).makeKey()
            null
        } catch (e: SignInException) {
            e.error
        }

        assertEquals(SignInError.SCREEN_LOCK_NOT_SET, error)
        assertFalse(keyStore().containsAlias(ApprovalKeySpec.ALIAS))
    }

    @Test
    fun aPinIsAScreenLockAndADeviceWithNoneHasNone() {
        val security = SystemDeviceSecurity(context)
        val before = security.hasScreenLock()

        setPin()

        assertFalse(before)
        assertTrue(security.hasScreenLock())
        assertEquals(ApprovalUnlock.DEVICE_CREDENTIAL, security.approvalUnlock())
    }

    private companion object {
        const val PIN = "1357"
    }
}
