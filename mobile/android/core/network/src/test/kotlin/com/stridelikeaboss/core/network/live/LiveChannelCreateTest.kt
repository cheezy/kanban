package com.stridelikeaboss.core.network.live

import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The channel `LiveChannel.create` builds sends the socket token alone, follows no redirect and runs as a daemon. */
class LiveChannelCreateTest {
    private val server = MockWebServer()
    private val screen = CoroutineScope(Dispatchers.Unconfined)

    @Before
    fun start() {
        server.start()
    }

    @After
    fun stop() {
        screen.cancel()
        server.close()
    }

    @Test
    fun `connects to the server's socket with a token from the API`() = runTest {
        server.enqueue(MockResponse.Builder().code(FORBIDDEN).build())

        listen(LiveChannel.create(FixtureStrideApi(), server.url("/").toString()))
        val request = server.takeRequest(WAIT_SECONDS, TimeUnit.SECONDS)

        assertEquals("/api/socket/websocket", request?.url?.encodedPath)
        assertEquals("EXAMPLE-socket-token-for-previews-only", request?.url?.queryParameter("token"))
    }

    @Test
    fun `sends no bearer token with the socket`() = runTest {
        server.enqueue(MockResponse.Builder().code(FORBIDDEN).build())

        listen(LiveChannel.create(FixtureStrideApi(), server.url("/").toString()))
        val request = server.takeRequest(WAIT_SECONDS, TimeUnit.SECONDS)

        assertEquals("/api/socket/websocket", request?.url?.encodedPath)
        assertNull(request?.headers?.get("Authorization"))
    }

    @Test
    fun `follows no redirect from the socket`() {
        server.enqueue(MockResponse.Builder().code(MOVED).addHeader("Location", server.url("/elsewhere")).build())
        server.enqueue(MockResponse.Builder().code(FORBIDDEN).build())

        listen(LiveChannel.create(FixtureStrideApi(), server.url("/").toString()))
        server.takeRequest(WAIT_SECONDS, TimeUnit.SECONDS)
        val next = server.takeRequest(AFTER_FIRST_RETRY_MILLIS, TimeUnit.MILLISECONDS)

        assertNotEquals("/elsewhere", next?.url?.encodedPath)
    }

    @Test
    fun `runs on a daemon thread of its own`() {
        server.enqueue(MockResponse.Builder().code(FORBIDDEN).build())

        listen(LiveChannel.create(FixtureStrideApi(), server.url("/").toString()))
        server.takeRequest(WAIT_SECONDS, TimeUnit.SECONDS)
        // Under test a running coroutine adds " @coroutine#1" to its thread's name.
        val lanes = Thread.getAllStackTraces().keys.filter { it.name.startsWith("stride-live") }

        assertTrue("its thread runs", lanes.isNotEmpty())
        assertEquals(emptyList<Thread>(), lanes.filterNot(Thread::isDaemon))
    }

    private fun listen(live: LiveChannel) {
        screen.launch { live.updates(LiveTopic.INBOX).collect {} }
    }

    private companion object {
        const val FORBIDDEN = 403
        const val MOVED = 301
        const val WAIT_SECONDS = 5L

        /** Past the channel's own retry a second after the refusal, so a followed redirect would have come first. */
        const val AFTER_FIRST_RETRY_MILLIS = 1_500L
    }
}
