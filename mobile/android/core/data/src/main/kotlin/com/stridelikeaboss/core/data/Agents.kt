package com.stridelikeaboss.core.data

import java.time.Instant

/** The agents working for the person and the goals they work on, in the server's order. */
public data class AgentRoster(val agents: List<Agent>, val goals: List<AgentGoal>)

/** An agent as the Agents screen shows it; [ownerId] tells apart two agents with one name. */
public data class Agent(
    val name: String,
    val ownerId: Int?,
    val status: AgentStatus,
    val stuck: Boolean,
    val dormant: Boolean,
    val lastActiveAt: Instant?,
    val currentTask: AgentTask?
)

/** What the agent does now; a status this app does not know reads as idle. */
public enum class AgentStatus {
    WORKING,
    WAITING,
    IDLE
}

/** The task an agent holds now. */
public data class AgentTask(val identifier: String, val title: String)

/** A goal an agent works on, with its tasks counted by where they stand. */
public data class AgentGoal(
    val id: Int,
    val identifier: String,
    val title: String,
    val counts: AgentGoalCounts,
    val hookFailed: Boolean
)

/** A goal's tasks: all of them, the done ones, and those in Doing, in Review and blocked. */
public data class AgentGoalCounts(val total: Int, val completed: Int, val doing: Int, val review: Int, val blocked: Int)

/** The roster the cache kept and when it was fetched. */
public data class CachedRoster(val roster: AgentRoster, val fetchedAt: Instant)
