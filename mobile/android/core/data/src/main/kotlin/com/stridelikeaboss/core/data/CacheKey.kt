package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.GoalFilter
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import com.stridelikeaboss.core.network.generated.models.MeAgentsResponse
import com.stridelikeaboss.core.network.generated.models.MeBoardListResponse
import com.stridelikeaboss.core.network.generated.models.MeColumnPageResponse
import com.stridelikeaboss.core.network.generated.models.MeGoalDetailResponse
import com.stridelikeaboss.core.network.generated.models.MeGoalListResponse
import com.stridelikeaboss.core.network.generated.models.MeResponse
import com.stridelikeaboss.core.network.generated.models.MeTargetDetailResponse
import com.stridelikeaboss.core.network.generated.models.MeTargetListResponse
import com.stridelikeaboss.core.network.generated.models.MeTaskDetailResponse
import com.stridelikeaboss.core.network.generated.models.NotificationSettingsResponse
import com.stridelikeaboss.core.network.generated.models.ReviewDetailResponse
import com.stridelikeaboss.core.network.generated.models.ReviewFileDiffResponse
import com.stridelikeaboss.core.network.generated.models.ReviewQueueResponse
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.serializer

/**
 * Which response an entry holds, and how many of a kind the cache keeps: the
 * last 20 opened reviews, tasks, board columns, targets and goals (design
 * section 11). The slug is stored, so renaming one empties its entries.
 */
internal enum class CacheKind(val slug: String, val limit: Int? = null) {
    Decisions("decisions"),
    ReviewQueue("review-queue"),
    Review("review", OPENED_LIMIT),
    ReviewFile("review-file"),
    Task("task", OPENED_LIMIT),
    Boards("boards"),
    BoardColumn("board-column", OPENED_LIMIT),
    Agents("agents"),
    Targets("targets"),
    Target("target", OPENED_LIMIT),
    Goal("goal", OPENED_LIMIT),
    Goals("goals"),
    Settings("settings"),
    CaptureBoard("capture-board")
}

internal const val OPENED_LIMIT = 20

/**
 * Where one API response is cached, and the type it decodes to. A key with a
 * parent is a child entry, such as a review's file: it can be stored only
 * while its parent is cached, and goes when the parent goes. A child's
 * generation (the review's files version) replaces the parent's other
 * generations when it is stored.
 */
public class CacheKey<T> internal constructor(
    internal val kind: CacheKind,
    itemId: String,
    internal val serializer: KSerializer<T>,
    internal val parent: CacheKey<*>? = null,
    internal val generation: String? = null
) {
    internal val id: String = "${kind.slug}:$itemId"

    /** The review this entry belongs to, whose decision removes it. */
    internal val reviewId: String? = when (kind) {
        CacheKind.Review -> id
        else -> parent?.reviewId
    }

    /**
     * A key is public once code in another module, its tests included,
     * names it; the rest wait, internal, for the task that builds their screen.
     */
    public companion object {
        private const val ME = "me"

        internal val decisions: CacheKey<DecisionListResponse> =
            CacheKey(CacheKind.Decisions, ME, DecisionListResponse.serializer())

        internal val reviewQueue: CacheKey<ReviewQueueResponse> =
            CacheKey(CacheKind.ReviewQueue, ME, ReviewQueueResponse.serializer())

        internal val boards: CacheKey<MeBoardListResponse> =
            CacheKey(CacheKind.Boards, ME, MeBoardListResponse.serializer())

        internal val agents: CacheKey<MeAgentsResponse> =
            CacheKey(CacheKind.Agents, ME, MeAgentsResponse.serializer())

        internal val targets: CacheKey<MeTargetListResponse> =
            CacheKey(CacheKind.Targets, ME, MeTargetListResponse.serializer())

        public val notificationSettings: CacheKey<NotificationSettingsResponse> =
            CacheKey(CacheKind.Settings, "notifications", NotificationSettingsResponse.serializer())

        /** The board a New task last saved to, which the next New task opens on. */
        internal val captureBoard: CacheKey<Int> = CacheKey(CacheKind.CaptureBoard, ME, Int.serializer())

        internal val me: CacheKey<MeResponse> = CacheKey(CacheKind.Settings, ME, MeResponse.serializer())

        internal fun review(taskId: Int): CacheKey<ReviewDetailResponse> =
            CacheKey(CacheKind.Review, "$taskId", ReviewDetailResponse.serializer())

        internal fun reviewFile(taskId: Int, index: Int, filesVersion: String): CacheKey<ReviewFileDiffResponse> =
            CacheKey(
                CacheKind.ReviewFile,
                "$taskId/$index/$filesVersion",
                ReviewFileDiffResponse.serializer(),
                parent = review(taskId),
                generation = filesVersion
            )

        internal fun task(id: Int): CacheKey<MeTaskDetailResponse> =
            CacheKey(CacheKind.Task, "$id", MeTaskDetailResponse.serializer())

        internal fun boardColumn(boardId: Int, column: String): CacheKey<MeColumnPageResponse> =
            CacheKey(CacheKind.BoardColumn, "$boardId/$column", MeColumnPageResponse.serializer())

        internal fun target(id: Int): CacheKey<MeTargetDetailResponse> =
            CacheKey(CacheKind.Target, "$id", MeTargetDetailResponse.serializer())

        internal fun goal(id: Int): CacheKey<MeGoalDetailResponse> =
            CacheKey(CacheKind.Goal, "$id", MeGoalDetailResponse.serializer())

        /** The goals list under [filter], or every goal when it is null. */
        internal fun goals(filter: GoalFilter?): CacheKey<MeGoalListResponse> =
            CacheKey(CacheKind.Goals, filter?.name ?: "all", MeGoalListResponse.serializer())
    }
}
