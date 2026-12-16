package com.stridelikeaboss.feature.review

import com.stridelikeaboss.core.data.ChangesAnswer
import com.stridelikeaboss.core.data.ChangesRefusal
import com.stridelikeaboss.core.data.ChangesSend
import com.stridelikeaboss.core.data.ChangesSource
import com.stridelikeaboss.core.data.ReviewConflict
import dagger.Lazy
import java.util.UUID
import javax.inject.Inject

/**
 * One Send of Request changes under a new key, sent again once with the same
 * key and body after a transport failure. A review that left the person's
 * hands is forgotten with its diffs.
 */
internal class RequestChangesFlow(private val source: Lazy<ChangesSource>, private val newKey: () -> String) {
    @Inject
    constructor(source: Lazy<ChangesSource>) : this(source, { UUID.randomUUID().toString() })

    suspend fun send(target: ChangesTarget, notes: String): ChangesResult {
        val key = newKey()
        val first = source.get().requestChanges(target.taskId, target.reviewRequestedAt, notes, key)
        val sent = if (first == ChangesSend.Unreachable) {
            source.get().requestChanges(target.taskId, target.reviewRequestedAt, notes, key)
        } else {
            first
        }
        return when (sent) {
            is ChangesSend.Answered -> result(target.taskId, sent.answer)
            ChangesSend.Unreachable -> ChangesResult.Problem(RequestChangesProblem.FAILED)
        }
    }

    private suspend fun result(taskId: Int, answer: ChangesAnswer): ChangesResult = when (answer) {
        ChangesAnswer.Requested -> {
            source.get().forget(taskId)
            ChangesResult.Sent
        }

        is ChangesAnswer.Conflict -> {
            if (answer.conflict is ReviewConflict.AlreadyDecided) source.get().forget(taskId)
            ChangesResult.Conflict(answer.conflict)
        }

        ChangesAnswer.Gone -> {
            source.get().forget(taskId)
            ChangesResult.Gone
        }

        is ChangesAnswer.Refused -> refusal(answer.reason)
    }

    private fun refusal(reason: ChangesRefusal): ChangesResult = when (reason) {
        ChangesRefusal.PLAN_REQUIRED -> ChangesResult.PlanRequired
        ChangesRefusal.NOTES_REFUSED -> ChangesResult.Problem(RequestChangesProblem.NOTES_REFUSED)
        ChangesRefusal.NOT_ALLOWED -> ChangesResult.Problem(RequestChangesProblem.NOT_ALLOWED)
        ChangesRefusal.RATE_LIMITED, ChangesRefusal.FAILED -> ChangesResult.Problem(RequestChangesProblem.FAILED)
    }
}

/** How one Send ended, as the sheet shows it. */
internal sealed interface ChangesResult {
    data object Sent : ChangesResult

    data class Conflict(val conflict: ReviewConflict) : ChangesResult

    data object Gone : ChangesResult

    data object PlanRequired : ChangesResult

    data class Problem(val problem: RequestChangesProblem) : ChangesResult
}
