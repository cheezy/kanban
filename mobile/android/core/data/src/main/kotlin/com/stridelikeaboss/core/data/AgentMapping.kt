package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.MeAgent
import com.stridelikeaboss.core.network.generated.models.MeAgentGoal
import com.stridelikeaboss.core.network.generated.models.MeAgentGoalCounts
import com.stridelikeaboss.core.network.generated.models.MeAgents

/**
 * The server's agents and goals as the app shows them, in the server's order,
 * with no count below 0; public for a debug build's stub, which reads the fixtures.
 */
public fun MeAgents.toRoster(): AgentRoster = AgentRoster(
    agents = agents.map { agent -> agent.toAgent() },
    goals = goals.map { goal -> goal.toGoal() }
)

private fun MeAgent.toAgent(): Agent = Agent(
    name = name,
    ownerId = owner?.id,
    status = when (status) {
        MeAgent.Status.working -> AgentStatus.WORKING
        MeAgent.Status.waiting -> AgentStatus.WAITING
        else -> AgentStatus.IDLE
    },
    stuck = stuck,
    dormant = dormant,
    lastActiveAt = lastActiveAt?.toInstant(),
    currentTask = currentTask?.let { task -> AgentTask(task.identifier, task.title) }
)

private fun MeAgentGoal.toGoal(): AgentGoal = AgentGoal(
    id = id,
    identifier = identifier,
    title = title,
    counts = counts.toCounts(),
    hookFailed = hookFailed
)

internal fun MeAgentGoalCounts.toCounts(): AgentGoalCounts = AgentGoalCounts(
    total = total.coerceAtLeast(0),
    completed = completed.coerceAtLeast(0),
    doing = doing.coerceAtLeast(0),
    review = review.coerceAtLeast(0),
    blocked = blocked.coerceAtLeast(0)
)
