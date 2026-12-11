package com.stridelikeaboss.core.network.live

import java.util.concurrent.Executor
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.receiveAsFlow
import okhttp3.OkHttpClient
import org.phoenixframework.Channel as PhoenixChannel
import org.phoenixframework.Socket

/**
 * Opens each [LiveConnection] over one JavaPhoenixClient [Socket] at
 * [endpoint], with its own single-use socket token and its own WebSocket.
 *
 * Every connection shares the one Socket because each Socket starts a pool of
 * up to eight threads it never stops, so a Socket per connect would leak them.
 * The Socket never reconnects or rejoins by itself: a connection that hears it
 * close disconnects it, which cancels the library's reconnect, the library's
 * own retry delays are [NEVER_MILLIS] in case one of its timers starts first,
 * and a connection that ends removes its channels from the Socket, so the next
 * open does not rejoin them. The library guards none of its state, so every
 * call made on the Socket here runs on [lane]'s one thread, and every callback
 * the library makes on its own threads hands its work to [lane], reading off
 * [lane] only the message it was given and, in the close callback, the
 * volatile `disconnecting`. The token travels only as the `token` connect
 * parameter, and the Socket's logger stays unset, so the URL that holds it is
 * written nowhere.
 */
internal class PhoenixSocket(
    private val endpoint: String,
    private val client: OkHttpClient,
    private val lane: Executor,
    private val joinTimeoutMillis: Long = JOIN_TIMEOUT_MILLIS
) : LiveConnector {
    @Volatile
    private var token = ""

    /** True while a connection disconnects the Socket, which calls its close callbacks again. */
    @Volatile
    private var disconnecting = false

    private var current: PhoenixConnection? = null
    private var built: Socket? = null

    override fun open(socketToken: String): LiveConnection {
        val connection = PhoenixConnection()
        lane.execute {
            current?.end()
            token = socketToken
            current = connection
            socket().connect()
        }
        return connection
    }

    private fun socket(): Socket = built ?: Socket(
        url = endpoint,
        paramsClosure = { mapOf("token" to token) },
        client = client
    ).also { socket ->
        socket.reconnectAfterMs = { NEVER_MILLIS }
        socket.rejoinAfterMs = { NEVER_MILLIS }
        // A transport left behind by an earlier connect can still open; only
        // the Socket's own transport counts.
        socket.onOpen { lane.execute { if (socket.isConnected) current?.opened() } }
        // A refused connect, such as for a used or expired token, closes too.
        socket.onClose { if (!disconnecting) lane.execute { current?.end() } }
        built = socket
    }

    private inner class PhoenixConnection : LiveConnection {
        private val queue = Channel<LiveConnectionEvent>(Channel.UNLIMITED)
        private val channels = mutableMapOf<LiveTopic, PhoenixChannel>()
        private var isClosed = false

        override val events: Flow<LiveConnectionEvent> = queue.receiveAsFlow()

        override fun join(topic: LiveTopic) {
            lane.execute { joinOnLane(topic) }
        }

        override fun leave(topic: LiveTopic) {
            lane.execute { channels.remove(topic)?.leave() }
        }

        override fun close() {
            lane.execute { end() }
        }

        fun opened() {
            queue.trySend(LiveConnectionEvent.Opened)
        }

        fun end() {
            isClosed = true
            val socket = socket()
            channels.values.forEach(socket::remove)
            channels.clear()
            if (current === this) {
                current = null
                disconnecting = true
                try {
                    socket.disconnect()
                } finally {
                    disconnecting = false
                }
            }
            queue.close()
        }

        private fun joinOnLane(topic: LiveTopic) {
            // A channel joined after the end would be sent on the next connection.
            if (isClosed) return
            val channel = socket().channel(topic.topic)
            channels[topic] = channel
            channel.on(topic.event) { message ->
                lane.execute { report(topic, channel, LiveConnectionEvent.Pushed(topic, message.payloadJson)) }
            }
            // A channel this connection left is not one the server closed.
            channel.onClose { lane.execute { report(topic, channel, LiveConnectionEvent.ChannelClosed(topic)) } }
            channel.join(joinTimeoutMillis)
                .receive("ok") { lane.execute { report(topic, channel, LiveConnectionEvent.Joined(topic)) } }
                .receive("error") { message ->
                    // The reply's `response` is already unwrapped into payload.
                    val reason = message.payload["reason"] as? String
                    lane.execute { report(topic, channel, LiveConnectionEvent.Refused(topic, reason)) }
                }
                .receive("timeout") {
                    lane.execute { report(topic, channel, LiveConnectionEvent.Refused(topic, null)) }
                }
        }

        /** Reports [event] unless [channel] is no longer this connection's channel for [topic]. */
        private fun report(topic: LiveTopic, channel: PhoenixChannel, event: LiveConnectionEvent) {
            if (channels[topic] === channel) queue.trySend(event)
        }
    }

    internal companion object {
        /** How long the server has to answer a join before it counts as refused. */
        const val JOIN_TIMEOUT_MILLIS = 10_000L

        /** The library's reconnect and rejoin delay: long enough that neither ever runs. */
        const val NEVER_MILLIS = Long.MAX_VALUE
    }
}
