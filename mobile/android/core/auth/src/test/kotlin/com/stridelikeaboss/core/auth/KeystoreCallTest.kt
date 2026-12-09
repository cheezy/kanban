package com.stridelikeaboss.core.auth

import java.io.IOException
import java.security.InvalidKeyException
import java.security.ProviderException
import javax.crypto.AEADBadTagException
import kotlin.coroutines.cancellation.CancellationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** What leaves a Keystore call: "not now" as an IOException, "for good" as itself. */
@RunWith(Parameterized::class)
class KeystoreCallTest(private val name: String, private val failure: Exception, private val mayPass: Boolean) {
    @Test
    fun `the call fails with the sorted failure`() {
        val thrown = assertThrows(name, Exception::class.java) {
            keystoreCall<Unit>(::isPassingRefusal) { throw failure }
        }

        assertEquals(name, mayPass, thrown is IOException)
        if (mayPass) assertSame(name, failure, thrown.cause) else assertSame(name, failure, thrown)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any>> = listOf(
            arrayOf("a ProviderException", ProviderException("busy"), true),
            arrayOf("an IllegalStateException", IllegalStateException("busy"), true),
            arrayOf("an IllegalArgumentException", IllegalArgumentException("busy"), true),
            arrayOf("an InvalidKeyException caused by a passing refusal", InvalidKeyException(PassingRefusal()), true),
            arrayOf("a bad tag", AEADBadTagException("tampered"), false),
            arrayOf("a cancellation", CancellationException("cancelled"), false)
        )
    }
}
