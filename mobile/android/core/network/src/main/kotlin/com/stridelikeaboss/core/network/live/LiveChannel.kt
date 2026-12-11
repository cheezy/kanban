package com.stridelikeaboss.core.network.live

import com.stridelikeaboss.core.network.StrideApi
import java.util.concurrent.Executors
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.onCompletion
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient

/** How [LiveChannel]'s socket stands. */
public enum class LiveState {
    /** Nobody listens, or the app is away. */
    IDLE,

    /** Asking for a socket token, or opening the socket with it. */
    CONNECTING,

    /** The socket is open and its channels joined or joining. */
    LIVE,

    /** The last connect failed; the next starts after a pause. */
    WAITING,

    /** The server refused the sign-in; nothing connects until a listener or [LiveLifecycle.resume] starts it again. */
    SIGNED_OUT,

    /** The plan does not include the app, or this version is too old; nothing connects until started again. */
    UNAVAILABLE
}

/** What a screen listens to: [LiveChannel]'s pushes and its socket's state. */
public interface LiveUpdates {
    /** The socket's state now, then each change. */
    public val state: StateFlow<LiveState>

    /**
     * [topic]'s newest state, at once when there is one, then each one it
     * pushes that differs from the last, for as long as the caller collects.
     */
    public fun updates(topic: LiveTopic): Flow<LiveUpdate>
}

/** What the app shell tells [LiveChannel] as the app comes and goes and the person signs out. */
public interface LiveLifecycle {
    /** The app came to the front: connect again at once with a new token, if anyone listens. */
    public fun resume()

    /** The app left the front: close the socket, keeping the last state for the return. */
    public fun stop()

    /** The person signed out: close the socket and drop every last state. */
    public fun forget()
}

/**
 * The app's one live socket, carrying `me:inbox` and `me:agents`
 * (docs/api/me_channels.md), joined only while someone listens to [updates].
 *
 * Every connect asks for a new single-use socket token and opens a new
 * WebSocket; nothing reconnects or rejoins by itself. When a socket closes, a
 * join is refused or the server closes a channel, the channel pauses for the
 * next of [RETRY_DELAYS], then asks for a new token, and the token request
 * says why it closed: a refused sign-in signs the app out and drops the last
 * state, and a plan without the app or a version too old (403, 426) stops it
 * as [LiveState.UNAVAILABLE]. A join of every listened channel starts the
 * pauses over. Each channel pushes its whole state on join and after each
 * change, so a listener gets the newest state, never a merge of events.
 *
 * Its state is touched only on its own one thread, the [dispatcher] [create]
 * gives it.
 */
public class LiveChannel internal constructor(
    private val socketToken: suspend () -> SocketTokenAnswer,
    private val connector: LiveConnector,
    dispatcher: CoroutineDispatcher
) : LiveLifecycle,
    LiveUpdates {
    private val scope = CoroutineScope(SupervisorJob() + dispatcher)
    private val latest = LiveTopic.entries.associateWith { MutableStateFlow<LiveUpdate?>(null) }
    private val listeners = mutableMapOf<LiveTopic, Int>()
    private val joined = mutableSetOf<LiveTopic>()
    private val accepted = mutableSetOf<LiveTopic>()
    private val current = MutableStateFlow(LiveState.IDLE)
    private var connection: LiveConnection? = null
    private var opened = false
    private var run: Job? = null
    private var failures = 0
    private var away = false

    override val state: StateFlow<LiveState> = current.asStateFlow()

    /** Two listeners of one topic share one join. */
    override fun updates(topic: LiveTopic): Flow<LiveUpdate> = latest.getValue(topic)
        .filterNotNull()
        .onStart { scope.launch { listen(topic) } }
        .onCompletion { scope.launch { stopListening(topic) } }

    override fun resume() {
        scope.launch {
            away = false
            if (listeners.isNotEmpty()) restart()
        }
    }

    override fun stop() {
        scope.launch {
            away = true
            stopRunning()
            settle()
        }
    }

    override fun forget() {
        scope.launch {
            dropLatest()
            stopRunning()
            settle()
        }
    }

    private fun listen(topic: LiveTopic) {
        listeners[topic] = (listeners[topic] ?: 0) + 1
        join(topic)
        if (run?.isActive != true && !away) restart()
    }

    private fun stopListening(topic: LiveTopic) {
        val left = (listeners[topic] ?: return) - 1
        if (left > 0) {
            listeners[topic] = left
            return
        }
        listeners.remove(topic)
        latest.getValue(topic).value = null
        accepted.remove(topic)
        if (joined.remove(topic)) connection?.leave(topic)
        if (listeners.isEmpty()) {
            stopRunning()
            settle()
        }
    }

    private fun restart() {
        stopRunning()
        failures = 0
        run = scope.launch { keepConnected() }
    }

    private fun stopRunning() {
        run?.cancel()
        run = null
        closeConnection()
    }

    private suspend fun keepConnected() {
        while (true) {
            current.value = LiveState.CONNECTING
            val answer = socketToken()
            currentCoroutineContext().ensureActive()
            when (answer) {
                is SocketTokenAnswer.Token -> stayConnected(answer.value)
                SocketTokenAnswer.SignedOut -> return end(LiveState.SIGNED_OUT)
                SocketTokenAnswer.Unavailable -> return end(LiveState.UNAVAILABLE)
                SocketTokenAnswer.Failed -> Unit
            }
            current.value = LiveState.WAITING
            delay(RETRY_DELAYS[minOf(failures, RETRY_DELAYS.lastIndex)])
            failures += 1
        }
    }

    private suspend fun stayConnected(token: String) {
        val connection = connector.open(token)
        this.connection = connection
        try {
            connection.events.collect { event -> handle(event, connection) }
        } finally {
            // After a stop or a restart this finds nothing left to close: their
            // next run is queued behind this cancelled one on the one thread.
            closeConnection()
        }
    }

    private fun handle(event: LiveConnectionEvent, connection: LiveConnection) {
        when (event) {
            LiveConnectionEvent.Opened -> {
                opened = true
                current.value = LiveState.LIVE
                listeners.keys.forEach(::join)
            }

            is LiveConnectionEvent.Joined -> {
                accepted += event.topic
                // One channel joining is no good connect while another is refused.
                if (accepted.containsAll(listeners.keys)) failures = 0
            }

            // The next token request finds out why: it is refused when the
            // sign-in has ended or the plan has lapsed.
            is LiveConnectionEvent.Refused, is LiveConnectionEvent.ChannelClosed -> connection.close()

            is LiveConnectionEvent.Pushed -> deliver(event.topic, event.payload)
        }
    }

    private fun join(topic: LiveTopic) {
        val connection = connection ?: return
        if (!opened || topic in joined) return
        joined += topic
        connection.join(topic)
    }

    private fun deliver(topic: LiveTopic, payload: String) {
        if (topic !in listeners) return
        val update = topic.decode(payload) ?: return
        latest.getValue(topic).value = update
    }

    /** Ends the run that called it, in [state]: it stays there until a listener or [resume] starts again. */
    private fun end(state: LiveState) {
        if (state == LiveState.SIGNED_OUT) dropLatest()
        current.value = state
    }

    private fun closeConnection() {
        connection?.close()
        connection = null
        opened = false
        joined.clear()
        accepted.clear()
    }

    private fun dropLatest() {
        latest.values.forEach { it.value = null }
    }

    /** Shows idle, unless the server said why nothing connects. */
    private fun settle() {
        if (current.value != LiveState.SIGNED_OUT && current.value != LiveState.UNAVAILABLE) {
            current.value = LiveState.IDLE
        }
    }

    public companion object {
        /** The pauses after each failed connect in a row; the last repeats. */
        internal val RETRY_DELAYS = listOf(1.seconds, 2.seconds, 5.seconds, 10.seconds, 30.seconds)

        /**
         * The app's live channel on [serverOrigin], asking [api] for each
         * socket token. Its own daemon thread runs it, so it never keeps a
         * process alive, and its WebSocket client carries no access token and
         * no authenticator, so it never refreshes one, and follows no redirect.
         */
        public fun create(api: StrideApi, serverOrigin: String): LiveChannel {
            val lane = Executors.newSingleThreadExecutor { task ->
                Thread(task, "stride-live").apply { isDaemon = true }
            }
            val client = OkHttpClient.Builder()
                .followRedirects(false)
                .build()
            val socket = PhoenixSocket("${serverOrigin.trimEnd('/')}/api/socket", client, lane)
            return LiveChannel({ SocketTokenAnswer.from(api) }, socket, lane.asCoroutineDispatcher())
        }
    }
}
