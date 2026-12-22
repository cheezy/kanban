package com.stridelikeaboss.core.data

import java.time.Instant

/** Which goals a list holds; the server picks them, and no target means open goals outside a target. */
public enum class GoalsFilter {
    OPEN,
    DONE,
    NO_TARGET
}

/** One goal of a list, on any board the person can see. */
public data class ListedGoal(
    val id: Int,
    val identifier: String,
    val title: String,
    val board: String,
    /** The name of the target the goal is part of, or null when it is part of none. */
    val target: String?,
    val completed: Boolean,
    val counts: AgentGoalCounts,
    val waitingOnYou: Int,
    val hookFailed: Boolean
)

/** How many goals each filter matches, which the server sends with any filter's page. */
public data class GoalFilterCounts(val open: Int, val done: Int, val noTarget: Int)

/** One page of a filter's goals, newest first; [total] counts the filter's goals on all its pages. */
public data class GoalPage(
    val goals: List<ListedGoal>,
    val counts: GoalFilterCounts,
    val total: Int,
    /** The page after this one, or null on the last. */
    val nextPage: Int?
)

/** A filter's first page as the cache kept it, and when it was fetched. */
public data class CachedGoalPage(val page: GoalPage, val fetchedAt: Instant)
