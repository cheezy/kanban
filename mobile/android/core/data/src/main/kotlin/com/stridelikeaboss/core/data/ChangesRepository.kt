package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.ApiFailure
import com.stridelikeaboss.core.network.SessionException
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.RequestReviewChangesRequest
import java.time.OffsetDateTime

/**
 * A request for changes through the one API client. A refusal is sorted by
 * its status, and a 403 by its body's `error`; a 403 whose body says nothing
 * reads as not allowed.
 */
internal class ChangesRepository(private val api: StrideApi, private val cache: Cache) : ChangesSource {
    override suspend fun requestChanges(
        taskId: Int,
        reviewRequestedAt: OffsetDateTime?,
        notes: String,
        idempotencyKey: String
    ): ChangesSend = apiCall(
        { send(taskId, RequestReviewChangesRequest(reviewRequestedAt, notes), idempotencyKey) },
        { refused -> ChangesSend.Answered(answer(refused.status, refused.body)) }
    ) { failure ->
        when (failure) {
            ApiFailure.UNREACHABLE -> ChangesSend.Unreachable
            ApiFailure.REFUSED -> ChangesSend.Answered(ChangesAnswer.Refused(ChangesRefusal.FAILED))
        }
    }

    /** A sign-in the server refused sends nothing again, so it is a failure, not a transport one to resend. */
    private suspend fun send(taskId: Int, request: RequestReviewChangesRequest, idempotencyKey: String): ChangesSend =
        try {
            api.requestMyReviewChanges(taskId, request, idempotencyKey)
            ChangesSend.Answered(ChangesAnswer.Requested)
        } catch (_: SessionException.SignedOut) {
            ChangesSend.Answered(ChangesAnswer.Refused(ChangesRefusal.FAILED))
        }

    override suspend fun forget(taskId: Int) {
        cache.forgetReviewQuietly(taskId)
    }

    companion object {
        /** What a refusal with [status] and [body] means for the request. */
        fun answer(status: Int, body: String?): ChangesAnswer = when (status) {
            FORBIDDEN -> ChangesAnswer.Refused(
                if (refusalField(body, ERROR) == PLAN_REQUIRED) {
                    ChangesRefusal.PLAN_REQUIRED
                } else {
                    ChangesRefusal.NOT_ALLOWED
                }
            )

            NOT_FOUND -> ChangesAnswer.Gone

            CONFLICT -> ReviewConflict.fromBody(body)?.let { conflict -> ChangesAnswer.Conflict(conflict) }
                ?: ChangesAnswer.Refused(ChangesRefusal.FAILED)

            UNPROCESSABLE -> ChangesAnswer.Refused(ChangesRefusal.NOTES_REFUSED)

            TOO_MANY_REQUESTS -> ChangesAnswer.Refused(ChangesRefusal.RATE_LIMITED)

            else -> ChangesAnswer.Refused(ChangesRefusal.FAILED)
        }

        private const val FORBIDDEN = 403
        private const val NOT_FOUND = 404
        private const val CONFLICT = 409
        private const val UNPROCESSABLE = 422
        private const val TOO_MANY_REQUESTS = 429
        private const val ERROR = "error"
        private const val PLAN_REQUIRED = "plan_required"
    }
}

/** The app's requests for changes over its one API client and cache. */
public fun changesSource(api: StrideApi, cache: Cache): ChangesSource = ChangesRepository(api, cache)
