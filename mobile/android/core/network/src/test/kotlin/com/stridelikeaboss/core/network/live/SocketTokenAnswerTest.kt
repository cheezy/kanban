package com.stridelikeaboss.core.network.live

import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SocketTokenAnswerTest {
    @Test
    fun `a token the server gives is the answer`() = runTest {
        val answer = SocketTokenAnswer.from(FixtureStrideApi())

        assertEquals("EXAMPLE-socket-token-for-previews-only", (answer as SocketTokenAnswer.Token).value)
    }

    @Test
    fun `a token never prints its value`() {
        assertEquals("Token(redacted)", SocketTokenAnswer.Token("secret-socket-token").toString())
    }

    @Test
    fun `a cancellation passes through`() = runTest {
        val thrown = try {
            SocketTokenAnswer.from(FailingApi(CancellationException("left")))
            null
        } catch (e: CancellationException) {
            e
        }

        assertTrue(thrown is CancellationException)
    }
}
