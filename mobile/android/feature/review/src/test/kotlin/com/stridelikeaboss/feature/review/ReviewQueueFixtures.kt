package com.stridelikeaboss.feature.review

import com.stridelikeaboss.core.data.CachedReviewQueue
import com.stridelikeaboss.core.data.Decision
import com.stridelikeaboss.core.data.DecisionAction
import com.stridelikeaboss.core.data.DecisionDetail
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSection
import com.stridelikeaboss.core.data.DecisionVerdict
import com.stridelikeaboss.core.data.QueuedReview
import com.stridelikeaboss.core.data.ReviewChangeSize
import com.stridelikeaboss.core.data.ReviewQueue
import com.stridelikeaboss.core.data.ReviewQueueSource
import java.time.Clock
import java.time.Duration
import java.time.Instant
import java.time.ZoneOffset
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow

internal val NOW: Instant = Instant.parse("2026-12-11T10:00:00Z")
internal val FIXED_CLOCK: Clock = Clock.fixed(NOW, ZoneOffset.UTC)

/** The three rows of the AndroidReviewQueue board, in its order. */
internal object QueuedReviews {
    val seatCount = review(
        taskId = 2701,
        identifier = "W2701",
        title = "Add seat count to org admin page",
        priority = "critical",
        agent = "Claude",
        holdsUp = 3,
        waited = Duration.ofMinutes(2),
        verdicts = listOf(true, true, false, true),
        note = "The member query sits in the LiveView, not the Organizations context.",
        size = ReviewChangeSize(files = 4, large = false)
    )

    val billingExport = billing(approvable = false)

    /** The same large change as the server sends it to a tablet, which may still approve it. */
    val billingExportOnTablet = billing(approvable = true)

    val auditLog = review(
        taskId = 2690,
        identifier = "W2690",
        title = "Sign audit log entries",
        priority = "medium",
        agent = "Claude",
        holdsUp = 1,
        waited = Duration.ofHours(1),
        verdicts = listOf(true, null, true, true),
        note = null,
        size = ReviewChangeSize(files = null, large = false)
    )

    val all: List<QueuedReview> = listOf(seatCount, billingExport, auditLog)

    /** The board's rows as the server sends them to a tablet, which keeps Approve on a large change. */
    val onTablet: List<QueuedReview> = listOf(seatCount, billingExportOnTablet, auditLog)

    fun queue(reviews: List<QueuedReview> = all): ReviewQueue = ReviewQueue(reviews)

    private fun billing(approvable: Boolean): QueuedReview = review(
        taskId = 2694,
        identifier = "W2694",
        title = "Export invoices as CSV from the billing page",
        priority = "high",
        agent = "Codex",
        holdsUp = 0,
        waited = Duration.ofMinutes(25),
        verdicts = listOf(true, true, true, true),
        note = null,
        size = ReviewChangeSize(files = 14, large = true),
        approvable = approvable
    )

    fun review(
        taskId: Int,
        identifier: String,
        title: String,
        priority: String?,
        agent: String?,
        holdsUp: Int,
        waited: Duration,
        verdicts: List<Boolean?>,
        note: String?,
        size: ReviewChangeSize?,
        approvable: Boolean = true
    ): QueuedReview = QueuedReview(
        decision = Decision(
            id = "review-$taskId",
            since = NOW.minus(waited),
            taskId = taskId,
            boardId = 7,
            boardName = "Billing",
            identifier = identifier,
            title = title,
            priority = priority,
            agent = agent,
            holdsUp = holdsUp,
            actions = listOfNotNull(
                DecisionAction.OPEN_REVIEW,
                DecisionAction.APPROVE.takeIf { approvable },
                DecisionAction.REQUEST_CHANGES,
                DecisionAction.OPEN_ON_WEB
            ),
            webUrl = "https://www.stridelikeaboss.com/boards/7/tasks/$taskId",
            detail = DecisionDetail.Review(
                verdicts = DecisionSection.entries.zip(verdicts) { section, passed ->
                    DecisionVerdict(section, passed)
                },
                firstFailedNote = note
            )
        ),
        taskId = taskId,
        size = size
    )
}

/** A [ReviewQueueSource] whose answers, inbox changes, reconnects and network a test drives. */
internal class FakeReviewQueue : ReviewQueueSource {
    var loads = 0
        private set

    /** What each load answers; a test swaps it to hold an answer back or fail. */
    var answer: suspend () -> Answer = { Answer.Queue(QueuedReviews.queue(), NOW) }

    /** Whether each answer handed to the screen was shown. */
    val shown = mutableListOf<Boolean>()
    var saved: CachedReviewQueue? = null
    val changes = MutableSharedFlow<Unit>()
    val reconnected = MutableSharedFlow<Unit>()
    val network = MutableStateFlow(true)

    override suspend fun load(show: (ReviewQueue, Instant) -> Boolean): DecisionLoad {
        loads += 1
        return when (val next = answer()) {
            is Answer.Queue -> {
                shown += show(next.queue, next.fetchedAt)
                DecisionLoad.Loaded
            }

            is Answer.Fail -> DecisionLoad.Failed(next.error)
        }
    }

    override suspend fun cached(): CachedReviewQueue? = saved

    override fun inboxChanges(): Flow<Unit> = changes

    override fun reconnects(): Flow<Unit> = reconnected

    override fun online(): Flow<Boolean> = network

    /** Holds the next load's answer until the test sends one through the returned gate. */
    fun holdNext(): CompletableDeferred<Answer> {
        val gate = CompletableDeferred<Answer>()
        answer = { gate.await() }
        return gate
    }

    sealed interface Answer {
        data class Queue(val queue: ReviewQueue, val fetchedAt: Instant) : Answer

        data class Fail(val error: DecisionError) : Answer
    }
}
