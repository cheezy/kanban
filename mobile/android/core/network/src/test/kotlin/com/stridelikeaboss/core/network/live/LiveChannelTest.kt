package com.stridelikeaboss.core.network.live

import app.cash.turbine.test
import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LiveChannelTest {
    private val decisions = SharedFixtures.body("listMyDecisions")
    private val agents = SharedFixtures.body("listMyAgents")
    private val answers = ArrayDeque<SocketTokenAnswer>()
    private val askedAt = mutableListOf<Long>()
    private val connector = FakeConnector()
    private var tokenGate: CompletableDeferred<Unit>? = null

    @Test
    fun `joins me inbox once the socket opens and delivers the state it pushes`() = liveTest {
        val live = liveChannel()
        val inbox = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)

        val socket = openSocket()
        socket.send(LiveConnectionEvent.Joined(LiveTopic.INBOX))
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, decisions))
        runCurrent()

        assertEquals(listOf(LiveTopic.INBOX), socket.joins)
        assertEquals(LiveTopic.INBOX.decode(decisions), inbox.awaitItem())
    }

    @Test
    fun `one socket carries both channels, each getting only its own state`() = liveTest {
        val live = liveChannel()
        val inbox = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val roster = live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)

        val socket = openSocket()
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.AGENTS, agents))
        runCurrent()

        assertEquals(1, connector.opened.size)
        assertEquals(listOf(LiveTopic.INBOX, LiveTopic.AGENTS), socket.joins)
        assertEquals(LiveTopic.AGENTS.decode(agents), roster.awaitItem())
        inbox.expectNoEvents()
    }

    @Test
    fun `two listeners of one channel share one join`() = liveTest {
        val live = liveChannel()
        val first = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val second = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)

        val socket = openSocket()
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, decisions))
        runCurrent()

        assertEquals(listOf(LiveTopic.INBOX), socket.joins)
        assertEquals(LiveTopic.INBOX.decode(decisions), first.awaitItem())
        assertEquals(LiveTopic.INBOX.decode(decisions), second.awaitItem())
    }

    @Test
    fun `a listener that comes before the socket opens joins once it opens`() = liveTest {
        val live = liveChannel()
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()

        live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)
        val socket = openSocket()

        assertEquals(emptyList<LiveTopic>(), socket.early)
        assertEquals(listOf(LiveTopic.INBOX, LiveTopic.AGENTS), socket.joins)
    }

    @Test
    fun `one of two listeners leaving keeps the channel for the other`() = liveTest {
        val live = liveChannel()
        val first = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val second = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val socket = openSocket()

        first.cancel()
        runCurrent()
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, decisions))
        runCurrent()

        assertEquals(emptyList<LiveTopic>(), socket.leaves)
        assertEquals(LiveTopic.INBOX.decode(decisions), second.awaitItem())
    }

    @Test
    fun `the same state pushed again is not delivered again`() = liveTest {
        val live = liveChannel()
        val inbox = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val socket = openSocket()
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, decisions))
        runCurrent()
        inbox.awaitItem()

        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, decisions))
        runCurrent()

        inbox.expectNoEvents()
    }

    @Test
    fun `a new listener gets the newest state at once, with no second join`() = liveTest {
        val live = liveChannel()
        val first = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val socket = openSocket()
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, decisions))
        runCurrent()
        first.awaitItem()

        val later = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()

        assertEquals(LiveTopic.INBOX.decode(decisions), later.awaitItem())
        assertEquals(listOf(LiveTopic.INBOX), socket.joins)
        assertEquals(1, connector.opened.size)
    }

    @Test
    fun `a push that does not decode is dropped`() = liveTest {
        val live = liveChannel()
        val inbox = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val socket = openSocket()

        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, """{"data":{"items":"none"}}"""))
        runCurrent()

        inbox.expectNoEvents()
    }

    @Test
    fun `a push on a channel nobody listens to is dropped`() = liveTest {
        val live = liveChannel()
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val socket = openSocket()
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.AGENTS, agents))
        runCurrent()

        val roster = live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)
        runCurrent()

        roster.expectNoEvents()
    }

    @Test
    fun `a dropped socket connects again a second later with a new token and rejoins`() = liveTest {
        val live = liveChannel()
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val first = openSocket()
        first.send(LiveConnectionEvent.Joined(LiveTopic.INBOX))

        first.drop()
        runCurrent()
        advanceTimeBy(1.seconds)
        val second = openSocket()

        assertEquals(listOf("token-1", "token-2"), connector.tokens)
        assertEquals(listOf(0L, 1_000L), askedAt)
        assertEquals(listOf(LiveTopic.INBOX), second.joins)
    }

    @Test
    fun `a join refused for an expired token closes the socket, then asks for a new token and rejoins`() = liveTest {
        val live = liveChannel()
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val first = openSocket()

        first.send(LiveConnectionEvent.Refused(LiveTopic.INBOX, "unauthorized"))
        runCurrent()
        assertTrue(first.closed)
        advanceTimeBy(1.seconds)
        val second = openSocket()

        assertEquals(listOf("token-1", "token-2"), connector.tokens)
        assertEquals(listOf(LiveTopic.INBOX), second.joins)
    }

    @Test
    fun `a channel the server closes closes the socket and joins again on a new one`() = liveTest {
        val live = liveChannel()
        live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)
        val first = openSocket()

        first.send(LiveConnectionEvent.ChannelClosed(LiveTopic.AGENTS))
        runCurrent()
        assertTrue(first.closed)
        advanceTimeBy(1.seconds)
        val second = openSocket()

        assertEquals(listOf(LiveTopic.AGENTS), second.joins)
    }

    @Test
    fun `a plain close followed by a refused socket token signs out and drops the last state`() = liveTest {
        val live = liveChannel()
        val inbox = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val socket = openSocket()
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, decisions))
        runCurrent()
        inbox.awaitItem()
        answers += SocketTokenAnswer.SignedOut

        socket.drop()
        runCurrent()
        advanceTimeBy(1.seconds)
        runCurrent()

        assertEquals(LiveState.SIGNED_OUT, live.state.value)
        advanceTimeBy(60.seconds)
        assertEquals(2, askedAt.size)
        assertEquals(1, connector.opened.size)
        answers += SocketTokenAnswer.SignedOut
        val later = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()
        later.expectNoEvents()
    }

    @Test
    fun `failed token requests pause 1, 2, 5, 10 and then 30 seconds between tries`() = liveTest {
        val live = liveChannel()
        repeat(7) { answers += SocketTokenAnswer.Failed }

        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()
        advanceTimeBy(80.seconds)

        assertEquals(listOf(0L, 1_000L, 3_000L, 8_000L, 18_000L, 48_000L, 78_000L), askedAt)
        assertEquals(LiveState.WAITING, live.state.value)
        live.stop()
        runCurrent()
    }

    @Test
    fun `a socket whose every channel joins starts the pauses over`() = liveTest {
        val live = liveChannel()
        repeat(2) { answers += SocketTokenAnswer.Failed }
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()
        advanceTimeBy(3.seconds)
        val socket = openSocket()
        socket.send(LiveConnectionEvent.Joined(LiveTopic.INBOX))

        socket.drop()
        runCurrent()
        advanceTimeBy(1.seconds)
        runCurrent()

        assertEquals(listOf(0L, 1_000L, 3_000L, 4_000L), askedAt)
    }

    @Test
    fun `a socket with one channel refused does not start the pauses over`() = liveTest {
        val live = liveChannel()
        repeat(2) { answers += SocketTokenAnswer.Failed }
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)
        runCurrent()
        advanceTimeBy(3.seconds)
        val socket = openSocket()

        socket.send(LiveConnectionEvent.Joined(LiveTopic.INBOX))
        socket.send(LiveConnectionEvent.Refused(LiveTopic.AGENTS, "plan_required"))
        runCurrent()
        advanceTimeBy(5.seconds)
        runCurrent()

        assertEquals(listOf(0L, 1_000L, 3_000L, 8_000L), askedAt)
    }

    @Test
    fun `a channel listened to again must join again before the pauses start over`() = liveTest {
        val live = liveChannel()
        repeat(2) { answers += SocketTokenAnswer.Failed }
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val roster = live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)
        runCurrent()
        advanceTimeBy(3.seconds)
        val socket = openSocket()
        socket.send(LiveConnectionEvent.Joined(LiveTopic.AGENTS))
        runCurrent()

        roster.cancel()
        runCurrent()
        live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)
        runCurrent()
        socket.send(LiveConnectionEvent.Joined(LiveTopic.INBOX))
        socket.send(LiveConnectionEvent.Refused(LiveTopic.AGENTS, "plan_required"))
        runCurrent()
        advanceTimeBy(5.seconds)
        runCurrent()

        assertEquals(listOf(0L, 1_000L, 3_000L, 8_000L), askedAt)
    }

    @Test
    fun `resuming starts the pauses over`() = liveTest {
        val live = liveChannel()
        repeat(4) { answers += SocketTokenAnswer.Failed }
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()
        advanceTimeBy(4.seconds)

        live.stop()
        runCurrent()
        live.resume()
        runCurrent()
        advanceTimeBy(1.seconds)
        runCurrent()

        assertEquals(listOf(0L, 1_000L, 3_000L, 4_000L, 5_000L), askedAt)
        live.stop()
        runCurrent()
    }

    @Test
    fun `a plan without the app or a version too old stops as unavailable`() = liveTest {
        val live = liveChannel()
        answers += SocketTokenAnswer.Unavailable

        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()
        advanceTimeBy(60.seconds)

        assertEquals(LiveState.UNAVAILABLE, live.state.value)
        assertEquals(1, askedAt.size)
        assertEquals(0, connector.opened.size)
    }

    @Test
    fun `stopping keeps saying unavailable`() = liveTest {
        val live = liveChannel()
        answers += SocketTokenAnswer.Unavailable
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()

        live.stop()
        runCurrent()

        assertEquals(LiveState.UNAVAILABLE, live.state.value)
    }

    @Test
    fun `forgetting after a sign-out keeps saying signed out`() = liveTest {
        val live = liveChannel()
        answers += SocketTokenAnswer.SignedOut
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()

        live.forget()
        runCurrent()

        assertEquals(LiveState.SIGNED_OUT, live.state.value)
    }

    @Test
    fun `forgetting closes the socket and drops every last state`() = liveTest {
        val live = liveChannel()
        val inbox = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val socket = openSocket()
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, decisions))
        runCurrent()
        inbox.awaitItem()

        live.forget()
        runCurrent()
        val later = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()

        assertTrue(socket.closed)
        later.expectNoEvents()
    }

    @Test
    fun `stopping closes the socket, keeps the last state and connects nothing until resumed`() = liveTest {
        val live = liveChannel()
        val inbox = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val socket = openSocket()
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, decisions))
        runCurrent()
        inbox.awaitItem()

        live.stop()
        runCurrent()
        val later = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()
        advanceTimeBy(60.seconds)

        assertTrue(socket.closed)
        assertEquals(LiveState.IDLE, live.state.value)
        assertEquals(LiveTopic.INBOX.decode(decisions), later.awaitItem())
        assertEquals(1, askedAt.size)
    }

    @Test
    fun `resuming connects again at once with a new token and rejoins`() = liveTest {
        val live = liveChannel()
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        openSocket()
        live.stop()
        runCurrent()

        live.resume()
        val second = openSocket()

        assertEquals(listOf("token-1", "token-2"), connector.tokens)
        assertEquals(listOf(LiveTopic.INBOX), second.joins)
    }

    @Test
    fun `resuming with nobody listening connects nothing`() = liveTest {
        val live = liveChannel()

        live.resume()
        runCurrent()

        assertEquals(0, askedAt.size)
    }

    @Test
    fun `a token that arrives after a stop opens no socket`() = liveTest {
        val live = liveChannel()
        val gate = CompletableDeferred<Unit>()
        tokenGate = gate
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()

        live.stop()
        runCurrent()
        gate.complete(Unit)
        runCurrent()

        assertEquals(0, connector.opened.size)
    }

    @Test
    fun `the last listener of a channel leaves it, and the last of all closes the socket`() = liveTest {
        val live = liveChannel()
        val inbox = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val roster = live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)
        val socket = openSocket()

        inbox.cancel()
        runCurrent()
        assertEquals(listOf(LiveTopic.INBOX), socket.leaves)
        assertTrue(!socket.closed)
        roster.cancel()
        runCurrent()

        assertTrue(socket.closed)
        assertEquals(LiveState.IDLE, live.state.value)
    }

    @Test
    fun `a channel's last listener leaving drops its state`() = liveTest {
        val live = liveChannel()
        live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)
        val inbox = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        val socket = openSocket()
        socket.send(LiveConnectionEvent.Pushed(LiveTopic.INBOX, decisions))
        runCurrent()
        inbox.awaitItem()

        inbox.cancel()
        runCurrent()
        val later = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()

        later.expectNoEvents()
    }

    @Test
    fun `a listener that comes while a new socket opens joins once it opens`() = liveTest {
        val live = liveChannel()
        live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        openSocket().drop()
        runCurrent()
        advanceTimeBy(1.seconds)
        runCurrent()

        live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)
        val second = openSocket()

        assertEquals(emptyList<LiveTopic>(), second.early)
        assertEquals(listOf(LiveTopic.INBOX, LiveTopic.AGENTS), second.joins)
    }

    @Test
    fun `a listener that leaves before the socket opens leaves no channel`() = liveTest {
        val live = liveChannel()
        live.updates(LiveTopic.AGENTS).listenIn(backgroundScope)
        val inbox = live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
        runCurrent()

        inbox.cancel()
        val socket = openSocket()

        assertEquals(emptyList<LiveTopic>(), socket.leaves)
        assertEquals(listOf(LiveTopic.AGENTS), socket.joins)
    }

    @Test
    fun `its state goes from idle to connecting, live, waiting and connecting again`() = liveTest {
        val live = liveChannel()

        live.state.test {
            assertEquals(LiveState.IDLE, awaitItem())
            live.updates(LiveTopic.INBOX).listenIn(backgroundScope)
            runCurrent()
            assertEquals(LiveState.CONNECTING, awaitItem())
            val socket = openSocket()
            assertEquals(LiveState.LIVE, awaitItem())
            socket.drop()
            runCurrent()
            assertEquals(LiveState.WAITING, awaitItem())
            advanceTimeBy(1.seconds)
            runCurrent()
            assertEquals(LiveState.CONNECTING, awaitItem())
        }
    }

    private fun liveTest(body: suspend TestScope.() -> Unit) = runTest { body() }

    private fun Flow<LiveUpdate>.listenIn(scope: CoroutineScope) = Listener(scope, this)

    /** A screen collecting one channel's updates, which a test reads after `runCurrent`. */
    private class Listener(scope: CoroutineScope, updates: Flow<LiveUpdate>) {
        private val received = ArrayDeque<LiveUpdate>()
        private val job = scope.launch { updates.collect(received::addLast) }

        fun awaitItem(): LiveUpdate = received.removeFirstOrNull() ?: throw AssertionError("No update arrived")

        fun expectNoEvents() {
            assertEquals(emptyList<LiveUpdate>(), received.toList())
        }

        fun cancel() {
            job.cancel()
        }
    }

    private fun TestScope.liveChannel(): LiveChannel = LiveChannel(
        socketToken = {
            askedAt += testScheduler.currentTime
            // A request can answer after its caller is cancelled, as a blocking call does.
            withContext(NonCancellable) { tokenGate?.await() }
            answers.removeFirstOrNull() ?: SocketTokenAnswer.Token("token-${askedAt.size}")
        },
        connector = connector,
        dispatcher = StandardTestDispatcher(testScheduler)
    )

    /** Runs what is due, then opens the socket LiveChannel asked for last. */
    private fun TestScope.openSocket(): FakeConnection {
        runCurrent()
        val socket = connector.opened.last()
        socket.send(LiveConnectionEvent.Opened)
        runCurrent()
        return socket
    }

    private class FakeConnector : LiveConnector {
        val opened = mutableListOf<FakeConnection>()
        val tokens = mutableListOf<String>()

        override fun open(socketToken: String): LiveConnection {
            tokens += socketToken
            return FakeConnection().also(opened::add)
        }
    }

    private class FakeConnection : LiveConnection {
        private val queue = Channel<LiveConnectionEvent>(Channel.UNLIMITED)
        val joins = mutableListOf<LiveTopic>()
        val leaves = mutableListOf<LiveTopic>()
        var closed = false
            private set

        /** The channels joined before the socket opened, which no server ever sees. */
        val early = mutableListOf<LiveTopic>()
        private var open = false

        override val events: Flow<LiveConnectionEvent> = queue.receiveAsFlow()

        override fun join(topic: LiveTopic) {
            if (open) joins += topic else early += topic
        }

        override fun leave(topic: LiveTopic) {
            leaves += topic
        }

        override fun close() {
            closed = true
            queue.close()
        }

        fun send(event: LiveConnectionEvent) {
            if (event == LiveConnectionEvent.Opened) open = true
            queue.trySend(event)
        }

        /** The server closed the socket. */
        fun drop() {
            queue.close()
        }
    }
}
