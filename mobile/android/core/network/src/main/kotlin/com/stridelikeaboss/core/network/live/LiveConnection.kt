package com.stridelikeaboss.core.network.live

import kotlinx.coroutines.flow.Flow

/**
 * One socket to the Stride server, opened with one single-use socket token.
 *
 * A connection is never used twice: once its events end, [LiveChannel] asks
 * for a new token and opens a new connection, so nothing reconnects or
 * rejoins by itself.
 */
internal interface LiveConnection {
    /** What the socket reports, until it closes or its connect is refused, when the flow ends. */
    val events: Flow<LiveConnectionEvent>

    fun join(topic: LiveTopic)

    fun leave(topic: LiveTopic)

    /** Closes the socket and ends [events]; a second call does nothing. */
    fun close()
}

/** Opens a [LiveConnection] with a single-use socket token. */
internal fun interface LiveConnector {
    fun open(socketToken: String): LiveConnection
}

/** What one [LiveConnection] reports. */
internal sealed interface LiveConnectionEvent {
    /** The socket is open, so channels can be joined. */
    data object Opened : LiveConnectionEvent

    /** The server accepted the join. Its full state follows as a push. */
    data class Joined(val topic: LiveTopic) : LiveConnectionEvent

    /**
     * The server refused the join, with the reason it gave (`unauthorized` or
     * `plan_required`), or null when the join timed out.
     */
    data class Refused(val topic: LiveTopic, val reason: String?) : LiveConnectionEvent

    /**
     * The server closed one channel and left the socket open, as it does when
     * the person loses access.
     */
    data class ChannelClosed(val topic: LiveTopic) : LiveConnectionEvent

    /** The channel pushed its event; [payload] is the event's JSON object. */
    data class Pushed(val topic: LiveTopic, val payload: String) : LiveConnectionEvent
}
