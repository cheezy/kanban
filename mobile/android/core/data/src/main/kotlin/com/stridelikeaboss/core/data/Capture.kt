package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.MeCaptureRequest

/** The kind of task New task saves. */
public enum class CaptureKind(internal val type: MeCaptureRequest.Type) {
    WORK(MeCaptureRequest.Type.work),
    DEFECT(MeCaptureRequest.Type.defect)
}

/** What a [CaptureSource.boards] found: the boards the person can change, fresh or kept, or nothing. */
public sealed interface CaptureLoad {
    /** The server's list, with the boards the person can only read left out. */
    public data class Loaded(val boards: List<Board>) : CaptureLoad

    /** The server gave no list; this is the device's copy, read-only boards left out. */
    public data class Kept(val boards: List<Board>) : CaptureLoad

    /** Neither the server nor the device had a list. */
    public data object Failed : CaptureLoad
}

/** What a save to a board's Backlog did. */
public sealed interface CaptureResult {
    public data object Saved : CaptureResult

    /** The server refused the title, with its first message. */
    public data class TitleRefused(val message: String) : CaptureResult

    /** The person's plan, or the board's, does not include the app. */
    public data object PlanRequired : CaptureResult

    /** The person can only read the board. */
    public data object Forbidden : CaptureResult

    /** The board is no longer one the person can reach. */
    public data object BoardGone : CaptureResult

    public data object NoBacklog : CaptureResult

    /** Backlog's WIP limit has no room for the task. */
    public data object BacklogFull : CaptureResult

    /** No answer the screen can use came. */
    public data object Failed : CaptureResult
}

/** What a refusal with [status] and [body] means for a save; a 403's body may not decode, so the status decides. */
internal fun captureRefusal(status: Int, body: String?): CaptureResult = when (status) {
    FORBIDDEN -> forbidden(body)
    NOT_FOUND -> CaptureResult.BoardGone
    UNPROCESSABLE -> unprocessable(body)
    else -> CaptureResult.Failed
}

private fun forbidden(body: String?): CaptureResult =
    if (refusalField(body, "error") == PLAN_REQUIRED) CaptureResult.PlanRequired else CaptureResult.Forbidden

/** A refused title names its field; a missing or full Backlog names its error; anything else failed. */
private fun unprocessable(body: String?): CaptureResult = when (refusalField(body, "error")) {
    NO_BACKLOG_COLUMN -> CaptureResult.NoBacklog
    WIP_LIMIT_REACHED -> CaptureResult.BacklogFull
    else -> refusalFieldError(body, "title")?.let(CaptureResult::TitleRefused) ?: CaptureResult.Failed
}

private const val FORBIDDEN = 403
private const val NOT_FOUND = 404
private const val UNPROCESSABLE = 422
private const val PLAN_REQUIRED = "plan_required"
private const val NO_BACKLOG_COLUMN = "no_backlog_column"
private const val WIP_LIMIT_REACHED = "wip_limit_reached"
