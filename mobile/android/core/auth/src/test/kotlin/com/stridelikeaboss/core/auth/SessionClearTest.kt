package com.stridelikeaboss.core.auth

import java.io.IOException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SessionClearTest {
    private val events = mutableListOf<String>()

    private fun TestScope.session(keyRefusals: Int = 0, tokenRefusals: Int = 0): SessionClear {
        var keysLeft = keyRefusals
        var tokensLeft = tokenRefusals
        val keys = object : ApprovalKeySource {
            override fun open(): KeyOpening = throw AssertionError("a sign-out opens no key")

            override fun delete(): Boolean {
                events += "key"
                return keysLeft-- <= 0
            }
        }
        val dispatcher: CoroutineDispatcher = StandardTestDispatcher(testScheduler)
        return StoredSessionClear(
            clearTokens = {
                events += "tokens"
                if (tokensLeft-- > 0) throw TokenStoreException(IOException("the disk failed"))
            },
            keys = keys,
            dispatcher = dispatcher
        )
    }

    @Test
    fun `the approval key goes before the tokens`() = runTest {
        assertTrue(session().clear())

        assertEquals(listOf("key", "tokens"), events)
    }

    @Test
    fun `a key the Keystore will not delete still clears the tokens`() = runTest {
        assertTrue(session(keyRefusals = 3).clear())

        assertEquals(listOf("key", "key", "key", "tokens"), events)
    }

    @Test
    fun `a key refused once is deleted at the second try`() = runTest {
        session(keyRefusals = 1).clear()

        assertEquals(listOf("key", "key", "tokens"), events)
    }

    @Test
    fun `a token store that refuses twice is cleared at the third try`() = runTest {
        assertTrue(session(tokenRefusals = 2).clear())

        assertEquals(listOf("key", "tokens", "tokens", "tokens"), events)
    }

    @Test
    fun `a token store that keeps refusing says the tokens are still there`() = runTest {
        assertFalse(session(tokenRefusals = 3).clear())

        assertEquals(listOf("key", "tokens", "tokens", "tokens"), events)
    }

    @Test
    fun `it pauses between tries and not after the last`() = runTest {
        session(tokenRefusals = 3).clear()

        assertEquals(2 * StoredSessionClear.PAUSE_MILLIS, currentTime)
    }
}
