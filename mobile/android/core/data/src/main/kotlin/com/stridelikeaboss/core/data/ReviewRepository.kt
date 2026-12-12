package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.ApiFailure
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.ReviewDetailResponse
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * A review from `GET /api/me/reviews/:id`, kept in the cache with the last
 * reviews opened. A 404 forgets the cached copy and its diffs; any other
 * failure becomes a [DecisionError], so nothing of the client's reaches a view model.
 */
public class ReviewRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val network: Flow<Boolean>,
    private val clock: Clock
) : ReviewSource {
    override suspend fun load(taskId: Int, show: (Review, Instant) -> Boolean): ReviewLoad {
        val epoch = cache.epoch()
        val fetch: Fetch = apiCall(
            { Fetch.Answer(api.getMyReview(taskId)) },
            { refused -> if (refused.status == NOT_FOUND) Fetch.Gone else Fetch.Failure(ApiFailure.REFUSED) }
        ) { failure -> Fetch.Failure(failure) }
        return when (fetch) {
            is Fetch.Failure -> ReviewLoad.Failed(fetch.error())

            Fetch.Gone -> {
                forget(taskId)
                ReviewLoad.Gone
            }

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                if (show(fetch.response.toReview(), fetchedAt)) keep(taskId, fetch.response, epoch, fetchedAt)
                ReviewLoad.Loaded
            }
        }
    }

    override suspend fun cached(taskId: Int): CachedReview? = try {
        cache.cached(CacheKey.review(taskId))?.let { kept -> CachedReview(kept.value.toReview(), kept.fetchedAt) }
    } catch (_: CacheException) {
        null
    }

    override fun online(): Flow<Boolean> = network

    /** A store refused after a wipe or a decision, or by a cache that cannot open now, leaves the screen as it is. */
    private suspend fun keep(taskId: Int, response: ReviewDetailResponse, epoch: CacheEpoch, fetchedAt: Instant) {
        try {
            cache.store(response, CacheKey.review(taskId), epoch, fetchedAt)
        } catch (_: CacheException) {
            // The answer is shown; only its offline copy is missing.
        }
    }

    /** A cache that cannot open now forgets the review at its next scrub, which `forgetReview` owes. */
    private suspend fun forget(taskId: Int) {
        try {
            cache.forgetReview(taskId)
        } catch (_: CacheException) {
            // The review is already refused for later stores; the scrub it owes runs at the next open.
        }
    }

    private sealed interface Fetch {
        data class Answer(val response: ReviewDetailResponse) : Fetch

        data object Gone : Fetch

        data class Failure(val failure: ApiFailure) : Fetch {
            fun error(): DecisionError = when (failure) {
                ApiFailure.UNREACHABLE -> DecisionError.UNREACHABLE
                ApiFailure.REFUSED -> DecisionError.REFUSED
            }
        }
    }

    public companion object {
        private const val NOT_FOUND = 404

        /** The app's repository over its one API client, cache and network state. */
        public fun create(
            api: StrideApi,
            cache: Cache,
            connectivity: Connectivity,
            clock: Clock = Clock.systemUTC()
        ): ReviewRepository = ReviewRepository(api = api, cache = cache, network = connectivity.online, clock = clock)
    }
}
