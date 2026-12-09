package com.stridelikeaboss.core.auth

import java.security.GeneralSecurityException
import java.security.InvalidKeyException
import java.security.KeyStoreException
import java.security.UnrecoverableKeyException
import javax.crypto.AEADBadTagException
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** When encrypting replaces the key: a key the Keystore can't use, never a refusal that may pass. */
@RunWith(Parameterized::class)
class KeyReplacementTest(
    private val name: String,
    private val failure: GeneralSecurityException,
    private val replaces: Boolean
) {
    @Test
    fun `the key is replaced only when it is unusable for good`() {
        assertEquals(name, replaces, replacesKey(failure, ::isPassingRefusal))
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any>> = listOf(
            arrayOf("an InvalidKeyException", InvalidKeyException("invalidated"), true),
            arrayOf("an UnrecoverableKeyException", UnrecoverableKeyException("damaged"), true),
            arrayOf("an InvalidKeyException caused by a passing refusal", InvalidKeyException(PassingRefusal()), false),
            arrayOf(
                "an UnrecoverableKeyException caused by a passing refusal",
                UnrecoverableKeyException("busy").apply { initCause(PassingRefusal()) },
                false
            ),
            arrayOf("a KeyStoreException", KeyStoreException("other"), false),
            arrayOf("a bad tag", AEADBadTagException("tampered"), false)
        )
    }
}
