package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.ApiFailure
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.ReviewFileDiffResponse
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * A review's file from `GET /api/me/reviews/:id/files/:index`, kept in the
 * cache under its review at its files version, so a forgotten review drops
 * it. A 409 reloads the review through [reviews] once and asks again by path.
 */
public class ReviewFileRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val reviews: ReviewSource,
    private val network: Flow<Boolean>,
    private val clock: Clock
) : ReviewFileSource {
    override suspend fun load(
        target: ReviewFileTarget,
        current: () -> Boolean,
        show: (ShownReviewFile) -> Boolean
    ): ReviewFileLoad = ask(target, moved = null, current, show)

    override suspend fun cached(target: ReviewFileTarget): CachedReviewFile? = try {
        cache.cached(key(target))?.let { kept -> CachedReviewFile(kept.value.toReviewFileDiff(), kept.fetchedAt) }
    } catch (_: CacheException) {
        null
    }

    override fun online(): Flow<Boolean> = network

    /** Asks for [target]; only a first answer, with [moved] still null, may reload the review on a 409. */
    private suspend fun ask(
        target: ReviewFileTarget,
        moved: ReviewFileMove?,
        current: () -> Boolean,
        show: (ShownReviewFile) -> Boolean
    ): ReviewFileLoad {
        val epoch = cache.epoch()
        val fetch: Fetch = apiCall(
            { Fetch.Answer(api.getMyReviewFile(target.taskId, target.index, target.filesVersion)) },
            { refused -> refusal(refused.status) }
        ) { failure -> Fetch.Failure(failure) }
        return when (fetch) {
            is Fetch.Failure -> ReviewFileLoad.Failed(fetch.error(), moved)

            Fetch.Gone -> ReviewFileLoad.Gone

            Fetch.Changed -> if (moved == null) reload(target, current, show) else ReviewFileLoad.Gone

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                if (show(ShownReviewFile(fetch.response.toReviewFileDiff(), fetchedAt, moved))) {
                    keep(fetch.response, key(target), epoch, fetchedAt)
                }
                ReviewFileLoad.Loaded
            }
        }
    }

    /** The files changed: the reloaded review names the path's new place, and a missing path is gone. */
    private suspend fun reload(
        target: ReviewFileTarget,
        current: () -> Boolean,
        show: (ShownReviewFile) -> Boolean
    ): ReviewFileLoad {
        var reloaded: Review? = null
        val load = reviews.load(target.taskId) { review, _ ->
            reloaded = review
            current()
        }
        val review = reloaded
        return when {
            load == ReviewLoad.Gone -> ReviewFileLoad.Gone
            load is ReviewLoad.Failed -> ReviewFileLoad.Failed(load.error)
            review == null -> ReviewFileLoad.Gone
            else -> moveTo(target, review)?.let { move -> ask(move.target, move, current, show) } ?: ReviewFileLoad.Gone
        }
    }

    private fun moveTo(target: ReviewFileTarget, review: Review): ReviewFileMove? {
        val file = review.files.firstOrNull { file -> file.path == target.path && file.index != null } ?: return null
        val index = file.index ?: return null
        return ReviewFileMove(target.copy(index = index, filesVersion = review.filesVersion), review.files)
    }

    /** A store refused because the review is not cached, was forgotten or the cache cannot open now leaves the file shown. */
    private suspend fun keep(
        response: ReviewFileDiffResponse,
        key: CacheKey<ReviewFileDiffResponse>,
        epoch: CacheEpoch,
        fetchedAt: Instant
    ) {
        try {
            cache.store(response, key, epoch, fetchedAt)
        } catch (_: CacheException) {
            // The answer is shown; only its offline copy is missing.
        }
    }

    private fun key(target: ReviewFileTarget): CacheKey<ReviewFileDiffResponse> =
        CacheKey.reviewFile(target.taskId, target.index, target.filesVersion)

    private sealed interface Fetch {
        data class Answer(val response: ReviewFileDiffResponse) : Fetch

        data object Gone : Fetch

        data object Changed : Fetch

        data class Failure(val failure: ApiFailure) : Fetch {
            fun error(): DecisionError = when (failure) {
                ApiFailure.UNREACHABLE -> DecisionError.UNREACHABLE
                ApiFailure.REFUSED -> DecisionError.REFUSED
            }
        }
    }

    public companion object {
        private const val NOT_FOUND = 404
        private const val CONFLICT = 409

        /** Any 409 is a change of files, as on iOS: the file route answers no other. */
        private fun refusal(status: Int): Fetch = when (status) {
            NOT_FOUND -> Fetch.Gone
            CONFLICT -> Fetch.Changed
            else -> Fetch.Failure(ApiFailure.REFUSED)
        }

        /** The app's repository over its one API client, cache, network state and review source. */
        public fun create(
            api: StrideApi,
            cache: Cache,
            connectivity: Connectivity,
            reviews: ReviewSource,
            clock: Clock = Clock.systemUTC()
        ): ReviewFileRepository = ReviewFileRepository(
            api = api,
            cache = cache,
            reviews = reviews,
            network = connectivity.online,
            clock = clock
        )
    }
}
