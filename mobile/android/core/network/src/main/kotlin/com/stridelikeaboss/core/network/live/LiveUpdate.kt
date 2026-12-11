package com.stridelikeaboss.core.network.live

import com.stridelikeaboss.core.network.generated.models.DecisionList
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import com.stridelikeaboss.core.network.generated.models.MeAgents
import com.stridelikeaboss.core.network.generated.models.MeAgentsResponse
import com.stridelikeaboss.core.network.strideJson
import java.time.DateTimeException
import kotlinx.serialization.SerializationException

/**
 * The two channels the app joins on its one socket, each with the one event
 * it pushes (docs/api/me_channels.md).
 */
public enum class LiveTopic(internal val topic: String, internal val event: String) {
    /** The person's decisions, as `GET /api/me/decisions` returns them. */
    INBOX("me:inbox", "decisions"),

    /** The agent roster and goal progress, as `GET /api/me/agents` returns them. */
    AGENTS("me:agents", "agents")
}

/**
 * A channel's whole state as it pushed it, the same body its REST route
 * answers with; each one replaces the last, and none is merged into another.
 */
public sealed interface LiveUpdate {
    /** `me:inbox`'s state: the body of GET /api/me/decisions. */
    public data class Decisions(val decisions: DecisionList) : LiveUpdate

    /** `me:agents`'s state: the body of GET /api/me/agents. */
    public data class Agents(val agents: MeAgents) : LiveUpdate
}

/**
 * Reads [payload], a push on this topic, with the API client's own JSON, or
 * null when it does not decode: a push is data from the server, never trusted
 * to have the shape the contract promises.
 */
internal fun LiveTopic.decode(payload: String): LiveUpdate? = try {
    when (this) {
        LiveTopic.INBOX -> LiveUpdate.Decisions(strideJson.decodeFromString<DecisionListResponse>(payload).data)
        LiveTopic.AGENTS -> LiveUpdate.Agents(strideJson.decodeFromString<MeAgentsResponse>(payload).data)
    }
} catch (_: SerializationException) {
    null
} catch (_: DateTimeException) {
    null
}
