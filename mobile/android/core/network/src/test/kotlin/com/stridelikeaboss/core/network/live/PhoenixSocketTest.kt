package com.stridelikeaboss.core.network.live

import app.cash.turbine.test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** PhoenixSocket over JavaPhoenixClient against a WebSocket server that plays Phoenix's side. */
class PhoenixSocketTest {
    private val server = MockWebServer()
    private lateinit var lane: ExecutorService
    private lateinit var socket: PhoenixSocket

    @Before
    fun start() {
        server.start()
        lane = Executors.newSingleThreadExecutor()
        socket = PhoenixSocket(server.url("/api/socket").toString(), OkHttpClient(), lane, JOIN_TIMEOUT_MILLIS)
    }

    @After
    fun stop() {
        opened.map(LiveConnection::close)
        lane.shutdown()
        lane.awaitTermination(WAIT_SECONDS, TimeUnit.SECONDS)
        server.close()
    }

    @Test
    fun `opens the socket at the Stride endpoint with the token and the protocol version as parameters`() = runTest {
        val phoenix = accept()

        connect("token-one").events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            val url = server.takeRequest().url
            assertEquals("/api/socket/websocket", url.encodedPath)
            assertEquals("token-one", url.queryParameter("token"))
            assertEquals("2.0.0", url.queryParameter("vsn"))
            phoenix.socket().close(1000, null)
            awaitComplete()
        }
    }

    @Test
    fun `a refused connect ends the connection`() = runTest {
        server.enqueue(MockResponse.Builder().code(403).build())

        connect("used").events.test {
            awaitComplete()
        }
    }

    @Test
    fun `a socket the server closes ends the connection, which never reconnects`() = runTest {
        val phoenix = accept()

        connect("token-one").events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            server.takeRequest()
            phoenix.socket().close(1000, null)
            awaitComplete()
        }

        assertNull(server.takeRequest(RECONNECT_WAIT_MILLIS, TimeUnit.MILLISECONDS))
    }

    @Test
    fun `the library's own reconnect never runs, even before the connection hears the close`() = runTest {
        val phoenix = accept()
        val held = CountDownLatch(1)

        connect("token-one").events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            server.takeRequest()
            lane.execute { held.await() }
            phoenix.socket().close(1000, null)
            assertNull(server.takeRequest(RECONNECT_WAIT_MILLIS, TimeUnit.MILLISECONDS))
            held.countDown()
            awaitComplete()
        }
    }

    @Test
    fun `closing the connection closes its socket`() = runTest {
        val phoenix = accept()

        connect("token-one").events.test {
            awaitItem()
            phoenix.socket()
            connection.close()
            awaitComplete()
        }

        assertTrue(phoenix.closed.await(WAIT_SECONDS, TimeUnit.SECONDS))
    }

    @Test
    fun `the library never joins a refused channel again`() = runTest {
        val phoenix = accept()

        connect("token-one").events.test {
            awaitItem()
            val join = phoenix.joinOf(LiveTopic.INBOX) { connection -> connection.join(LiveTopic.INBOX) }
            phoenix.reply(join, """{"status":"error","response":{"reason":"unauthorized"}}""")
            assertEquals(LiveConnectionEvent.Refused(LiveTopic.INBOX, "unauthorized"), awaitItem())
            assertNull(phoenix.frames.poll(REJOIN_WAIT_MILLIS, TimeUnit.MILLISECONDS))
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `joins a channel the server accepts`() = runTest {
        val phoenix = accept()

        connect("token-one").events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            joinAccepted(LiveTopic.INBOX, phoenix)
            assertEquals(LiveConnectionEvent.Joined(LiveTopic.INBOX), awaitItem())
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `a refused join carries the server's reason`() = runTest {
        val phoenix = accept()

        connect("token-one").events.test {
            awaitItem()
            val join = phoenix.joinOf(LiveTopic.AGENTS) { connection -> connection.join(LiveTopic.AGENTS) }
            phoenix.reply(join, """{"status":"error","response":{"reason":"plan_required"}}""")
            assertEquals(LiveConnectionEvent.Refused(LiveTopic.AGENTS, "plan_required"), awaitItem())
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `a join with no answer is refused when it times out`() = runTest {
        val phoenix = accept()

        connect("token-one").events.test {
            awaitItem()
            phoenix.joinOf(LiveTopic.INBOX) { connection -> connection.join(LiveTopic.INBOX) }
            assertEquals(LiveConnectionEvent.Refused(LiveTopic.INBOX, null), awaitItem())
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `a pushed state arrives as its JSON`() = runTest {
        val phoenix = accept()

        connect("token-one").events.test {
            awaitItem()
            val join = joinAccepted(LiveTopic.INBOX, phoenix)
            awaitItem()
            phoenix.push(join, "decisions", """{"data":{"items":[]}}""")
            val pushed = awaitItem() as LiveConnectionEvent.Pushed
            assertEquals(LiveTopic.INBOX, pushed.topic)
            assertEquals(Json.parseToJsonElement("""{"data":{"items":[]}}"""), Json.parseToJsonElement(pushed.payload))
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `a channel the server closes is reported`() = runTest {
        val phoenix = accept()

        connect("token-one").events.test {
            awaitItem()
            val join = joinAccepted(LiveTopic.AGENTS, phoenix)
            awaitItem()
            phoenix.push(join, "phx_close", "{}")
            assertEquals(LiveConnectionEvent.ChannelClosed(LiveTopic.AGENTS), awaitItem())
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `a channel it leaves is not reported as closed`() = runTest {
        val phoenix = accept()

        connect("token-one").events.test {
            awaitItem()
            val join = joinAccepted(LiveTopic.INBOX, phoenix)
            awaitItem()
            val leave = phoenix.nextFrame { connection.leave(LiveTopic.INBOX) }
            assertEquals("phx_leave", leave.event)
            phoenix.reply(leave, """{"status":"ok","response":{}}""")
            phoenix.push(join, "phx_close", "{}")
            // Each frame is read and reported in order, so a close would come first.
            joinAccepted(LiveTopic.AGENTS, phoenix)
            assertEquals(LiveConnectionEvent.Joined(LiveTopic.AGENTS), awaitItem())
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `a join after closing is sent on no later connection`() = runTest {
        accept()
        connect("token-one").events.test {
            awaitItem()
            connection.close()
            connection.join(LiveTopic.INBOX)
            awaitComplete()
        }
        val second = accept()

        connect("token-two").events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            val join = second.nextFrame { connection.join(LiveTopic.AGENTS) }
            assertEquals("me:agents", join.topic)
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `a new open ends the old connection and the new one still opens`() = runTest {
        accept()
        val old = connect("token-one")
        old.events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            accept()
            connect("token-two")
            awaitComplete()
        }

        connection.events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `closing an old connection again leaves the new one open`() = runTest {
        accept()
        val old = connect("token-one")
        old.events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            cancelAndIgnoreRemainingEvents()
        }
        val second = accept()

        connect("token-two").events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            second.socket()
            old.close()

            assertFalse(second.closed.await(RECONNECT_WAIT_MILLIS, TimeUnit.MILLISECONDS))
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `an old socket that opens late does not open the new connection`() = runTest {
        val second = PhoenixServer()
        // Each connect's request travels on its own connection, so the two can
        // reach the server in either order; the answer goes by the token.
        val answers = mapOf(
            "token-one" to upgrade(PhoenixServer(), EARLY_OPEN_MILLIS),
            "token-two" to upgrade(second, LATE_OPEN_MILLIS)
        )
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse =
                answers[request.url.queryParameter("token")] ?: MockResponse.Builder().code(404).build()
        }
        connect("token-one")
        // The server answers upgrades in the order they arrive, so the old one must arrive first.
        assertEquals("token-one", server.takeRequest().url.queryParameter("token"))

        connect("token-two").events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            joinAccepted(LiveTopic.INBOX, second)
            assertEquals(LiveConnectionEvent.Joined(LiveTopic.INBOX), awaitItem())
            cancelAndIgnoreRemainingEvents()
        }
    }

    @Test
    fun `a new connection rejoins none of the old one's channels`() = runTest {
        val first = accept()
        connect("token-one").events.test {
            awaitItem()
            joinAccepted(LiveTopic.INBOX, first)
            awaitItem()
            first.socket().close(1000, null)
            awaitComplete()
        }
        val second = accept()

        connect("token-two").events.test {
            assertEquals(LiveConnectionEvent.Opened, awaitItem())
            val join = second.nextFrame { connection.join(LiveTopic.AGENTS) }
            assertEquals("me:agents", join.topic)
            cancelAndIgnoreRemainingEvents()
        }
        server.takeRequest()
        assertEquals("token-two", server.takeRequest().url.queryParameter("token"))
    }

    /** The connection [connect] last opened, which each test's events belong to. */
    private val connection: LiveConnection get() = opened.last()
    private val opened = mutableListOf<LiveConnection>()

    private fun connect(token: String): LiveConnection = socket.open(token).also(opened::add)

    /** Joins [topic] and answers the join with ok, returning the join frame. */
    private fun joinAccepted(topic: LiveTopic, phoenix: PhoenixServer): Frame {
        val join = phoenix.joinOf(topic) { connection -> connection.join(topic) }
        phoenix.reply(join, """{"status":"ok","response":{}}""")
        return join
    }

    private fun PhoenixServer.joinOf(topic: LiveTopic, send: (LiveConnection) -> Unit): Frame {
        val join = nextFrame { send(connection) }
        assertEquals("phx_join", join.event)
        assertEquals(topic.topic, join.topic)
        return join
    }

    private fun accept(headersDelayMillis: Long = 0): PhoenixServer = PhoenixServer().also { phoenix ->
        server.enqueue(upgrade(phoenix, headersDelayMillis))
    }

    private fun upgrade(phoenix: PhoenixServer, headersDelayMillis: Long): MockResponse = MockResponse.Builder()
        .headersDelay(headersDelayMillis, TimeUnit.MILLISECONDS)
        .webSocketUpgrade(phoenix)
        .build()

    /** One frame the app sent, as Phoenix's protocol 2.0.0 lays it out. */
    private class Frame(val joinRef: String?, val ref: String?, val topic: String, val event: String)

    /** The server's side of one WebSocket: it records the app's frames, leaving heartbeats out, and answers as told. */
    private class PhoenixServer : WebSocketListener() {
        private val sockets = LinkedBlockingQueue<WebSocket>()
        private var webSocket: WebSocket? = null
        val frames = LinkedBlockingQueue<JsonArray>()

        override fun onOpen(webSocket: WebSocket, response: Response) {
            sockets.add(webSocket)
        }

        val closed = CountDownLatch(1)

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            closed.countDown()
            webSocket.close(code, null)
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            val frame = Json.parseToJsonElement(text).jsonArray
            if (frame[2].jsonPrimitive.content != "phoenix") frames.add(frame)
        }

        fun socket(): WebSocket = webSocket
            ?: (sockets.poll(WAIT_SECONDS, TimeUnit.SECONDS) ?: throw AssertionError("The app never opened the socket"))
                .also { webSocket = it }

        fun nextFrame(send: () -> Unit): Frame {
            socket()
            send()
            val frame = frames.poll(WAIT_SECONDS, TimeUnit.SECONDS) ?: throw AssertionError("The app sent nothing")
            return Frame(
                joinRef = frame[0].jsonPrimitive.contentOrNull,
                ref = frame[1].jsonPrimitive.contentOrNull,
                topic = frame[2].jsonPrimitive.content,
                event = frame[3].jsonPrimitive.content
            )
        }

        fun reply(to: Frame, payload: String) {
            socket().send("""[${to.joinRef.quoted()},${to.ref.quoted()},"${to.topic}","phx_reply",$payload]""")
        }

        fun push(join: Frame, event: String, payload: String) {
            socket().send("""[${join.joinRef.quoted()},null,"${join.topic}","$event",$payload]""")
        }

        private fun String?.quoted(): String = this?.let { "\"$it\"" } ?: "null"
    }

    private companion object {
        /** Shorter than the join timeout PhoenixSocket uses in the app, so a test waits for it. */
        const val JOIN_TIMEOUT_MILLIS = 500L

        /** Long past the library's own first reconnect, 10 ms after a drop, were it left on. */
        const val RECONNECT_WAIT_MILLIS = 300L

        /** Past the library's own first rejoin, a second after a refusal, were it left on. */
        const val REJOIN_WAIT_MILLIS = 1_300L

        const val WAIT_SECONDS = 5L

        /** The upgrade of a socket a newer open replaced, answered while the newer one waits. */
        const val EARLY_OPEN_MILLIS = 200L
        const val LATE_OPEN_MILLIS = 1_000L
    }
}
