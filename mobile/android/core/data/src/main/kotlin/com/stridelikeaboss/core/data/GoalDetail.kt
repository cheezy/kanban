package com.stridelikeaboss.core.data

import java.time.Instant

/**
 * One goal the person may see, with its tasks by column. The [counts] and
 * [archivedDone] are the server's, which count archived tasks the [tasks]
 * leave out.
 */
public data class GoalDetail(
    val id: Int,
    val identifier: String,
    val title: String,
    val boardId: Int,
    val board: String,
    /** The name of the target the goal is part of, or null when it is part of none. */
    val target: String?,
    val counts: AgentGoalCounts,
    val agents: List<String>,
    val archivedDone: Int,
    val tasks: Map<BoardColumn, List<GoalTask>>
)

/** A goal's live task; [agent] is null when no agent is on it. */
public data class GoalTask(
    val id: Int,
    val identifier: String,
    val title: String,
    /** The server's word that the person may decide the task's pending review. */
    val reviewable: Boolean,
    val agent: String?,
    val inColumnSince: Instant
)

/** The goal the cache kept and when it was fetched. */
public data class CachedGoal(val detail: GoalDetail, val fetchedAt: Instant)
