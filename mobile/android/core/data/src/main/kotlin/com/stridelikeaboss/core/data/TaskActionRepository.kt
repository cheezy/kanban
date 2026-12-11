package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.MeCommentRequest
import java.time.Duration
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * Now's moves, replies and attempts through the one API client. A refusal is
 * sorted by its status, and a 422 by its `error` code, since only the code
 * says whether the task is still movable.
 */
public class TaskActionRepository internal constructor(private val api: StrideApi) : TaskActions {
    override suspend fun moveToBacklog(taskId: Int): TaskActionOutcome = outcome { api.moveMyTaskToBacklog(taskId) }

    override suspend fun reply(taskId: Int, content: String): TaskActionOutcome =
        outcome { api.commentOnMyTask(taskId, MeCommentRequest(content)) }

    override suspend fun lastAttempt(goalId: Int): HookAttempt = apiCall({
        val attempt = api.getMyGoalAfterGoal(goalId).data
        HookAttempt.Reported(attempt.exitCode, attempt.durationMs?.let { ms -> Duration.ofMillis(ms.toLong()) })
    }) { HookAttempt.Unavailable }

    private suspend fun outcome(call: suspend () -> Unit): TaskActionOutcome = apiCall(
        {
            call()
            TaskActionOutcome.DONE
        },
        { refused -> refusal(refused.status, refused.body) }
    ) { TaskActionOutcome.FAILED }

    public companion object {
        /** The app's moves, replies and attempts over its one API client. */
        public fun create(api: StrideApi): TaskActions = TaskActionRepository(api)

        /** What a refusal with [status] and [body] means for the card. */
        internal fun refusal(status: Int, body: String?): TaskActionOutcome = when (status) {
            NOT_FOUND, CONFLICT -> TaskActionOutcome.TASK_MOVED

            FORBIDDEN -> TaskActionOutcome.NOT_ALLOWED

            UNPROCESSABLE -> when (errorOf(body)) {
                NOT_MOVABLE -> TaskActionOutcome.TASK_MOVED
                WIP_LIMIT_REACHED, NO_BACKLOG_COLUMN -> TaskActionOutcome.BACKLOG_UNAVAILABLE
                else -> TaskActionOutcome.FAILED
            }

            else -> TaskActionOutcome.FAILED
        }

        /** The refusal's `error` code, or null when the body has none or is not JSON. */
        private fun errorOf(body: String?): String? {
            val text = body ?: return null
            val error = try {
                (Json.parseToJsonElement(text) as? JsonObject)?.get("error") as? JsonPrimitive
            } catch (_: SerializationException) {
                null
            }
            return error?.content
        }

        private const val FORBIDDEN = 403
        private const val NOT_FOUND = 404
        private const val CONFLICT = 409
        private const val UNPROCESSABLE = 422
        private const val NOT_MOVABLE = "not_movable"
        private const val WIP_LIMIT_REACHED = "wip_limit_reached"
        private const val NO_BACKLOG_COLUMN = "no_backlog_column"
    }
}
