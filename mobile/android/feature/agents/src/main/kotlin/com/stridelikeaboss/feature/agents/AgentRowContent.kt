package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.Agent
import com.stridelikeaboss.core.data.AgentStatus
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.time.Instant

/**
 * One agent's row as the Agents board draws it: its name, what it works on,
 * when it was last active and its pill. A row opens nothing, so an idle agent
 * is no button and names no reason, as the contract gives none.
 */
@Immutable
internal data class AgentRowContent(
    /** The owner's id and the name, since two people's agents can share a name. */
    val id: String,
    val name: String,
    /** "W2711 · title", or Waiting for review, or none for an agent with no task. */
    val summary: AgentsText?,
    /** The identifier inside [summary], drawn in the code style. */
    val identifier: String?,
    val activity: AgentsText,
    val chip: AgentChip,
    /** Working, or waiting on a review: what "3 of 4 busy" counts. */
    val isBusy: Boolean
) {
    companion object {
        /** [agent]'s row, its last activity counted back from [now], the minute it is counted at. */
        fun of(agent: Agent, now: Instant): AgentRowContent {
            val task = agent.currentTask
            val summary = when {
                task != null -> AgentsText(DesignR.string.agent_on_task, listOf(task.identifier, task.title))
                agent.status == AgentStatus.WAITING -> AgentsText(DesignR.string.agent_waiting_review)
                else -> null
            }
            val lastActive = agent.lastActiveAt
            return AgentRowContent(
                id = "${agent.ownerId ?: "-"}/${agent.name}",
                name = agent.name,
                summary = summary,
                identifier = task?.identifier,
                activity = if (lastActive == null) {
                    AgentsText(DesignR.string.agent_no_activity)
                } else {
                    AgentsText(DesignR.string.agent_last_active, listOf(RelativeTime(minOf(lastActive, now), now)))
                },
                chip = AgentChip.of(agent),
                isBusy = agent.status != AgentStatus.IDLE
            )
        }
    }
}
