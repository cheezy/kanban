package com.stridelikeaboss.feature.agents

import androidx.annotation.StringRes
import com.stridelikeaboss.core.data.Agent
import com.stridelikeaboss.core.data.AgentStatus
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.StatusTone

/**
 * The state an agent's pill says, as the iOS app's `AgentChip` reads it:
 * Stuck whenever the server says so, then Doing, Review, and Idle or, after
 * 14 quiet days, Dormant; a status this build does not know reads as Idle.
 */
internal enum class AgentChip(@param:StringRes val label: Int, val tone: StatusTone) {
    STUCK(DesignR.string.agent_stuck, StatusTone.Blocked),
    DOING(DesignR.string.agent_chip_doing, StatusTone.Doing),
    REVIEW(DesignR.string.agent_chip_review, StatusTone.Review),
    IDLE(DesignR.string.agent_chip_idle, StatusTone.Backlog),
    DORMANT(DesignR.string.agent_dormant, StatusTone.Backlog);

    companion object {
        fun of(agent: Agent): AgentChip = when {
            agent.stuck -> STUCK
            agent.status == AgentStatus.WORKING -> DOING
            agent.status == AgentStatus.WAITING -> REVIEW
            agent.dormant -> DORMANT
            else -> IDLE
        }
    }
}
