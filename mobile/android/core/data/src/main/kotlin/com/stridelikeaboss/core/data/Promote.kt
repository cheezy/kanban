package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.MePromoteResponse

/**
 * What a move of Backlog tasks to Ready did. The server moves every chosen
 * task or none, so the only partial answer is a move where some tasks were
 * already in Ready.
 */
public sealed interface PromoteResult {
    /** [count] tasks moved; [alreadyReady] were in Ready and stayed put. */
    public data class Moved(val count: Int, val alreadyReady: Int) : PromoteResult

    /** [count] of the chosen tasks can no longer move, such as one someone else moved. */
    public data class NotPromotable(val count: Int) : PromoteResult

    /** Someone moved a task at the same moment. */
    public data object Conflict : PromoteResult

    /** The person may not change the board, or their plan does not allow it. */
    public data object Forbidden : PromoteResult

    /** Ready's WIP limit has no room for them. */
    public data object Full : PromoteResult

    public data object NoReadyColumn : PromoteResult

    /** The board or a chosen task or goal is no longer one the person can reach. */
    public data object Gone : PromoteResult

    /** The chosen goals and tasks come to more than the 100 tasks one promote moves. */
    public data object GoalTooLarge : PromoteResult

    /** No answer the screen can use came. */
    public data object Failed : PromoteResult
}

/** A promote's answer as the app shows it; public for a debug build's stub, which reads the fixtures. */
public fun MePromoteResponse.toPromoteResult(): PromoteResult =
    PromoteResult.Moved(`data`.promoted.size, `data`.alreadyReady.size)

/** What a refusal with [status] and [body] means for a promote of [chosen] ids. */
internal fun promoteRefusal(status: Int, body: String?, chosen: Int): PromoteResult = when (status) {
    FORBIDDEN -> PromoteResult.Forbidden
    NOT_FOUND -> PromoteResult.Gone
    CONFLICT -> PromoteResult.Conflict
    UNPROCESSABLE -> unprocessable(body, chosen)
    else -> PromoteResult.Failed
}

/** A 422 naming `goal_ids` is a promote that came to more than 100 tasks once its goals were expanded. */
private fun unprocessable(body: String?, chosen: Int): PromoteResult {
    if (refusalFieldError(body, GOAL_IDS) != null) return PromoteResult.GoalTooLarge
    return when (refusalField(body, "error")) {
        NOT_PROMOTABLE -> notPromotable(refusalCount(body, "task_ids") ?: chosen)
        WIP_LIMIT_REACHED -> PromoteResult.Full
        NO_READY_COLUMN -> PromoteResult.NoReadyColumn
        else -> PromoteResult.Failed
    }
}

/** A refusal that names no task the person chose reads as a task no longer in reach. */
private fun notPromotable(count: Int): PromoteResult =
    if (count > 0) PromoteResult.NotPromotable(count) else PromoteResult.Gone

private const val FORBIDDEN = 403
private const val NOT_FOUND = 404
private const val CONFLICT = 409
private const val UNPROCESSABLE = 422
private const val NOT_PROMOTABLE = "not_promotable"
private const val WIP_LIMIT_REACHED = "wip_limit_reached"
private const val NO_READY_COLUMN = "no_ready_column"
private const val GOAL_IDS = "goal_ids"
