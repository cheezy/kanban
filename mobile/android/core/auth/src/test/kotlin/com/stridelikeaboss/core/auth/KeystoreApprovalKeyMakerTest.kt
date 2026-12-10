package com.stridelikeaboss.core.auth

import java.math.BigInteger
import java.security.InvalidAlgorithmParameterException
import java.security.ProviderException
import java.security.spec.ECPoint
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

class KeystoreApprovalKeyMakerTest {
    /** A device whose answers to "is a screen lock set?" are scripted, one per ask; the last one repeats. */
    private class Locks(vararg answers: Boolean) : DeviceSecurity {
        private val answers = ArrayDeque(answers.toList())
        var unlock = ApprovalUnlock.DEVICE_CREDENTIAL

        override fun hasScreenLock(): Boolean = if (answers.size > 1) answers.removeFirst() else answers.first()

        override fun approvalUnlock(): ApprovalUnlock = unlock
    }

    private var generated = 0

    private fun generator(failure: Exception? = null) = ApprovalKeyGenerator {
        generated += 1
        failure?.let { throw it }
        POINT
    }

    @Test
    fun `the key is the generated point, encoded`() = runTest {
        val maker = KeystoreApprovalKeyMaker(Locks(true), generator(), StandardTestDispatcher(testScheduler))

        assertEquals(ApprovalPublicKey.encode(POINT), maker.makeKey().publicKey)
        assertEquals(1, generated)
    }

    @Test
    fun `a device with no screen lock generates nothing`() = runTest {
        val maker = KeystoreApprovalKeyMaker(Locks(false), generator(), StandardTestDispatcher(testScheduler))

        assertEquals(SignInError.SCREEN_LOCK_NOT_SET, errorOf(maker))
        assertEquals(0, generated)
    }

    @Test
    fun `a Keystore refusal with the screen lock still set is a failure`() = runTest {
        val refusing = generator(InvalidAlgorithmParameterException("refused"))
        val maker = KeystoreApprovalKeyMaker(Locks(true), refusing, StandardTestDispatcher(testScheduler))

        assertEquals(SignInError.FAILED, errorOf(maker))
    }

    @Test
    fun `a Keystore refusal after the screen lock was removed asks for a screen lock`() = runTest {
        val refusing = generator(InvalidAlgorithmParameterException("refused"))
        val maker = KeystoreApprovalKeyMaker(Locks(true, false), refusing, StandardTestDispatcher(testScheduler))

        assertEquals(SignInError.SCREEN_LOCK_NOT_SET, errorOf(maker))
    }

    @Test
    fun `a provider failure is a failure`() = runTest {
        val failing = generator(ProviderException("the Keystore is not there"))
        val maker = KeystoreApprovalKeyMaker(Locks(true), failing, StandardTestDispatcher(testScheduler))

        assertEquals(SignInError.FAILED, errorOf(maker))
    }

    @Test
    fun `the key prints redacted`() {
        assertEquals("ApprovalKey(redacted)", ApprovalKey("secret-looking").toString())
    }

    @Test
    fun `a device with a strong biometric gets a key`() = runTest {
        val security = Locks(true).apply { unlock = ApprovalUnlock.BIOMETRIC }
        val maker = KeystoreApprovalKeyMaker(security, generator(), StandardTestDispatcher(testScheduler))

        assertEquals(null, errorOf(maker))
        assertEquals(1, generated)
    }

    @Test
    fun `Android 9 or 10 with no biometric generates nothing and asks for one`() = runTest {
        val security = Locks(true).apply { unlock = ApprovalUnlock.BIOMETRIC_MISSING }
        val maker = KeystoreApprovalKeyMaker(security, generator(), StandardTestDispatcher(testScheduler))

        assertEquals(SignInError.BIOMETRIC_NOT_SET, errorOf(maker))
        assertEquals(0, generated)
    }

    @Test
    fun `a Keystore refusal after the biometric was removed asks for a biometric`() = runTest {
        val security = Locks(true).apply { unlock = ApprovalUnlock.BIOMETRIC }
        val refusing = ApprovalKeyGenerator {
            security.unlock = ApprovalUnlock.BIOMETRIC_MISSING
            throw InvalidAlgorithmParameterException("refused")
        }
        val maker = KeystoreApprovalKeyMaker(security, refusing, StandardTestDispatcher(testScheduler))

        assertEquals(SignInError.BIOMETRIC_NOT_SET, errorOf(maker))
    }

    private suspend fun errorOf(maker: KeystoreApprovalKeyMaker): SignInError? = try {
        maker.makeKey()
        null
    } catch (e: SignInException) {
        e.error
    }

    private companion object {
        val POINT = ECPoint(BigInteger.valueOf(7), BigInteger.valueOf(11))
    }
}
