package com.stridelikeaboss.feature.review

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.time.Instant

/**
 * What the Review queue shows, with the rows in the server's order. The
 * queue is offline while the network is down or the last request failed.
 */
@Immutable
internal data class ReviewQueueUiState(
    val rows: List<ReviewQueueRow> = emptyList(),
    val fetchedAt: Instant? = null,
    val online: Boolean = true,
    val lastLoadFailed: Boolean = false,
    val hasAnswer: Boolean = false,
    val refreshing: Boolean = false
) {
    /** The count the "N waiting on you" line names. */
    val waiting: Int get() = rows.size

    /** The waiting line shows only over rows. */
    val showsWaiting: Boolean get() = rows.isNotEmpty()

    val isOffline: Boolean get() = !online || lastLoadFailed

    /** The fetch time the offline banner names, or null when the queue is online or shows nothing fetched. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { isOffline }

    /** What the tablet's workspace says while no review is picked. */
    @get:StringRes
    val workspaceText: Int
        get() = when (content) {
            ReviewQueueContent.EMPTY -> DesignR.string.review_queue_empty
            else -> DesignR.string.review_workspace_pick
        }

    /** The review after [taskId] in the queue's order, wrapping round to the first, or null when none other waits. */
    fun nextAfter(taskId: Int): Int? {
        val waiting = rows.map(ReviewQueueRow::taskId)
        val place = waiting.indexOf(taskId)
        return (waiting.drop(place + 1) + waiting.take(place.coerceAtLeast(0))).firstOrNull()
    }

    /** The review below [taskId] in the queue, or null at its end; the first when the queue does not hold [taskId]. */
    fun below(taskId: Int?): Int? = rows.getOrNull(placeOf(taskId) + 1)?.taskId

    /** The review above [taskId] in the queue, or null at its start and when the queue does not hold [taskId]. */
    fun above(taskId: Int?): Int? = rows.getOrNull(placeOf(taskId) - 1)?.taskId

    private fun placeOf(taskId: Int?): Int = rows.indexOfFirst { row -> row.taskId == taskId }

    val content: ReviewQueueContent
        get() = when {
            rows.isNotEmpty() -> ReviewQueueContent.ROWS
            !hasAnswer -> if (isOffline) ReviewQueueContent.NOTHING_SAVED else ReviewQueueContent.LOADING
            else -> ReviewQueueContent.EMPTY
        }
}

/** What fills the queue below its header. */
internal enum class ReviewQueueContent {
    /** The first answer is on its way. */
    LOADING,

    /** Offline, with nothing saved on the device to show. */
    NOTHING_SAVED,

    /** No review waits on the person. */
    EMPTY,
    ROWS
}
