package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.DecisionItem
import com.stridelikeaboss.core.network.generated.models.DecisionReviewDetails
import com.stridelikeaboss.core.network.generated.models.ReviewQueueResponse
import java.time.Instant

/**
 * The reviews waiting on the person, in the server's order. [full] is true
 * when the server's list reached its cap, so a review it leaves out may still
 * be waiting.
 */
public data class ReviewQueue(val reviews: List<QueuedReview>, val full: Boolean = false)

/** A pending review: its decision, and its size when the server sent one. */
public data class QueuedReview(val decision: Decision, val taskId: Int, val size: ReviewChangeSize?)

/** A review's size: [files] is null when the server could not count them, and [large] the server's large-change mark. */
public data class ReviewChangeSize(val files: Int?, val large: Boolean)

/** What the cache kept of the queue and when it was fetched. */
public data class CachedReviewQueue(val queue: ReviewQueue, val fetchedAt: Instant)

/** The server's limit on the queue's length (`ReviewQueueResponse.data`'s `maxItems`). */
internal const val REVIEW_QUEUE_CAP: Int = 100

/** The queue as the app shows it: a review with no task, or a kind this app does not know, is left out. */
public fun ReviewQueueResponse.toQueue(server: String): ReviewQueue = ReviewQueue(
    reviews = data.mapNotNull { item -> item.toQueuedReview(server) },
    full = data.size >= REVIEW_QUEUE_CAP
)

/** The tasks the queue lists, whichever rows the app shows, so a pruning never removes a review it lists. */
internal val ReviewQueueResponse.listedTasks: Set<Int>
    get() = data.mapNotNullTo(HashSet()) { item -> item.taskId }

private fun DecisionItem.toQueuedReview(server: String): QueuedReview? {
    if (kind != DecisionItem.Kind.review) return null
    val decision = toDecision(server) ?: return null
    val taskId = decision.taskId ?: return null
    val size = details.decodeOrNull(DecisionReviewDetails.serializer())?.propertySize?.let { size ->
        ReviewChangeSize(files = size.files.coerceAtLeast(0).takeUnless { size.filesUnknown }, large = size.largeChange)
    }
    return QueuedReview(decision, taskId, size)
}
