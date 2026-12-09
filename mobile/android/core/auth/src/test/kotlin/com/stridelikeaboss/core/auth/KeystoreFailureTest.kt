package com.stridelikeaboss.core.auth

import java.io.IOException
import java.security.InvalidKeyException
import java.security.KeyStoreException
import java.security.ProviderException
import java.security.UnrecoverableKeyException
import javax.crypto.AEADBadTagException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** How each Keystore failure is sorted: "not now" keeps the stored pair, "for good" clears it. */
@RunWith(Parameterized::class)
class KeystoreFailureTest(private val name: String, private val failure: Exception, private val mayPass: Boolean) {
    @Test
    fun `the failure is sorted by whether it may pass`() {
        val sorted = keystoreFailure(failure, ::isPassingRefusal)

        assertEquals(name, mayPass, sorted is IOException)
        if (mayPass) assertSame(name, failure, sorted.cause) else assertSame(name, failure, sorted)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any>> = listOf(
            arrayOf("a ProviderException", ProviderException("busy"), true),
            arrayOf("an IllegalStateException", IllegalStateException("busy"), true),
            arrayOf("an IllegalArgumentException", IllegalArgumentException("busy"), true),
            arrayOf("an InvalidKeyException caused by a passing refusal", InvalidKeyException(PassingRefusal()), true),
            arrayOf(
                "an UnrecoverableKeyException with a passing refusal deeper down",
                UnrecoverableKeyException("busy").apply { initCause(IllegalStateException(PassingRefusal())) },
                true
            ),
            arrayOf("a bad tag", AEADBadTagException("tampered"), false),
            arrayOf("a lost key", KeyStoreException("The token key is gone"), false),
            arrayOf("an InvalidKeyException with no cause", InvalidKeyException("invalidated"), false),
            arrayOf(
                "an UnrecoverableKeyException caused by something else",
                UnrecoverableKeyException("gone").apply { initCause(IllegalStateException("gone")) },
                false
            )
        )
    }
}
