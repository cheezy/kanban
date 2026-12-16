package com.stridelikeaboss.feature.review

import com.stridelikeaboss.core.data.ChangesAnswer
import com.stridelikeaboss.core.data.ChangesSend
import com.stridelikeaboss.core.data.ChangesSource
import java.time.OffsetDateTime
import kotlinx.coroutines.CompletableDeferred

/** A [ChangesSource] whose answers a test sets, recording what was sent and forgotten. */
internal class FakeChangesSource : ChangesSource {
    /** Each send's answer in turn; the last one repeats. */
    var sends: List<ChangesSend> = listOf(ChangesSend.Answered(ChangesAnswer.Requested))

    val sent = mutableListOf<Sent>()
    val forgotten = mutableListOf<Int>()
    private var gate: CompletableDeferred<ChangesSend>? = null

    override suspend fun requestChanges(
        taskId: Int,
        reviewRequestedAt: OffsetDateTime?,
        notes: String,
        idempotencyKey: String
    ): ChangesSend {
        sent += Sent(taskId, reviewRequestedAt, notes, idempotencyKey)
        gate?.let { held ->
            gate = null
            return held.await()
        }
        return sends[minOf(sent.size, sends.size) - 1]
    }

    override suspend fun forget(taskId: Int) {
        forgotten += taskId
    }

    /** Holds the next send's answer until the test completes the returned gate. */
    fun holdNext(): CompletableDeferred<ChangesSend> = CompletableDeferred<ChangesSend>().also { held -> gate = held }

    data class Sent(val taskId: Int, val requestedAt: OffsetDateTime?, val notes: String, val key: String)
}

/** The sheet's target for the review the AndroidReview board draws. */
internal fun seatCountTarget(): ChangesTarget = ReviewContent(Reviews.seatCount).changesTarget()
