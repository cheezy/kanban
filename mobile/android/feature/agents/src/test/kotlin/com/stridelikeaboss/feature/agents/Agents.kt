package com.stridelikeaboss.feature.agents

import com.stridelikeaboss.core.data.Agent
import com.stridelikeaboss.core.data.AgentGoal
import com.stridelikeaboss.core.data.AgentGoalCounts
import com.stridelikeaboss.core.data.AgentRoster
import com.stridelikeaboss.core.data.AgentStatus
import com.stridelikeaboss.core.data.AgentTask
import java.time.Duration
import java.time.Instant

/** The Agents board's roster as the contract can carry it, at a fixed minute. */
internal object Agents {
    val now: Instant = Instant.parse("2026-12-17T14:00:00Z")

    val claude = Agent(
        name = "Claude Opus 4.6",
        ownerId = 12,
        status = AgentStatus.WORKING,
        stuck = false,
        dormant = false,
        lastActiveAt = now.minus(Duration.ofMinutes(4)),
        currentTask = AgentTask("W2711", "Export board to CSV")
    )

    val codex = Agent(
        name = "Codex",
        ownerId = 12,
        status = AgentStatus.WAITING,
        stuck = false,
        dormant = false,
        lastActiveAt = now.minus(Duration.ofMinutes(22)),
        currentTask = null
    )

    val cursor = Agent(
        name = "Cursor",
        ownerId = 12,
        status = AgentStatus.WORKING,
        stuck = true,
        dormant = false,
        lastActiveAt = now.minus(Duration.ofHours(3)),
        currentTask = AgentTask("W2698", "Retry failed webhook deliveries with backoff")
    )

    val aider = Agent(
        name = "Aider",
        ownerId = null,
        status = AgentStatus.IDLE,
        stuck = false,
        dormant = true,
        lastActiveAt = now.minus(Duration.ofDays(9)),
        currentTask = null
    )

    val fresh = Agent(
        name = "Gemini",
        ownerId = 12,
        status = AgentStatus.IDLE,
        stuck = false,
        dormant = false,
        lastActiveAt = null,
        currentTask = null
    )

    val export = AgentGoal(
        id = 4790,
        identifier = "G512",
        title = "Board export",
        counts = AgentGoalCounts(total = 9, completed = 4, doing = 2, review = 1, blocked = 0),
        hookFailed = false
    )

    val webhooks = AgentGoal(
        id = 4791,
        identifier = "G509",
        title = "Webhook reliability",
        counts = AgentGoalCounts(total = 6, completed = 6, doing = 0, review = 0, blocked = 0),
        hookFailed = true
    )

    val roster = AgentRoster(agents = listOf(claude, codex, cursor, aider), goals = listOf(export, webhooks))

    /** The screen showing [roster], fetched at [now], on [side]. */
    fun state(
        roster: AgentRoster = this.roster,
        side: AgentsSide = AgentsSide.AGENTS,
        online: Boolean = true
    ): AgentsUiState = AgentsUiState(
        side = side,
        rows = roster.agents.map { agent -> AgentRowContent.of(agent, now) },
        goals = roster.goals.map(AgentGoalCard::of),
        fetchedAt = now,
        online = online,
        hasAnswer = true
    )
}
