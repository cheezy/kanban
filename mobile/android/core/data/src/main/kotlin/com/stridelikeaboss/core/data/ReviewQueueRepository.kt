package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.ApiFailure
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.ReviewQueueResponse
import com.stridelikeaboss.core.network.live.LiveState
import com.stridelikeaboss.core.network.live.LiveTopic
import com.stridelikeaboss.core.network.live.LiveUpdate
import com.stridelikeaboss.core.network.live.LiveUpdates
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.filterIsInstance
import kotlinx.coroutines.flow.map

/**
 * The review queue from `GET /api/me/reviews`, kept in the cache, which it
 * keeps to the reviews the newest queue lists (iOS `ReviewQueueModel`). A
 * failure becomes a [DecisionError] here, so no exception of the client's or
 * the cache's reaches a view model.
 */
public class ReviewQueueRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val channel: LiveUpdates,
    private val network: Flow<Boolean>,
    private val server: String,
    private val clock: Clock
) : ReviewQueueSource {
    override suspend fun load(show: (ReviewQueue, Instant) -> Boolean): DecisionLoad {
        val epoch = cache.epoch()
        val fetch: Fetch = apiCall({ Fetch.Answer(api.listMyReviews()) }) { failure -> Fetch.Failure(failure) }
        return when (fetch) {
            is Fetch.Failure -> DecisionLoad.Failed(fetch.error())

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                val response = fetch.response
                val queue = response.toQueue(server)
                if (show(queue, fetchedAt)) {
                    keep(response, queue.full, epoch, fetchedAt)
                } else {
                    overtaken(response, queue.full, epoch)
                }
                DecisionLoad.Loaded
            }
        }
    }

    override suspend fun cached(): CachedReviewQueue? = try {
        cache.cached(CacheKey.reviewQueue)?.let { kept ->
            CachedReviewQueue(kept.value.toQueue(server), kept.fetchedAt)
        }
    } catch (_: CacheException) {
        null
    }

    override fun inboxChanges(): Flow<Unit> =
        channel.updates(LiveTopic.INBOX).filterIsInstance<LiveUpdate.Decisions>().map { }

    override fun reconnects(): Flow<Unit> = channel.state
        .map { state -> state == LiveState.LIVE }
        .distinctUntilChanged()
        .filter { live -> live }
        .drop(1)
        .map { }

    override fun online(): Flow<Boolean> = network

    /** A store refused after a wipe, or by a cache that cannot open now, leaves the screen as it is. */
    private suspend fun keep(response: ReviewQueueResponse, full: Boolean, epoch: CacheEpoch, fetchedAt: Instant) {
        try {
            cache.store(response, CacheKey.reviewQueue, epoch, fetchedAt)
        } catch (_: CacheException) {
            // The answer is shown; only its offline copy is missing.
        }
        if (full) return
        try {
            cache.forgetReviews(response.listedTasks, epoch)
        } catch (_: CacheException) {
            // The queue's refusal of late stores holds; the next queue removes what this one could not.
        }
    }

    /** A queue a newer one overtook still refuses a late store of a review it left out. */
    private suspend fun overtaken(response: ReviewQueueResponse, full: Boolean, epoch: CacheEpoch) {
        if (!full) cache.noteOvertakenQueue(response.listedTasks, epoch)
    }

    private sealed interface Fetch {
        data class Answer(val response: ReviewQueueResponse) : Fetch

        data class Failure(val failure: ApiFailure) : Fetch {
            fun error(): DecisionError = when (failure) {
                ApiFailure.UNREACHABLE -> DecisionError.UNREACHABLE
                ApiFailure.REFUSED -> DecisionError.REFUSED
            }
        }
    }

    public companion object {
        /** The app's repository over its one API client, cache, live channel and network state, for [server]'s pages. */
        public fun create(
            api: StrideApi,
            cache: Cache,
            channel: LiveUpdates,
            connectivity: Connectivity,
            server: String,
            clock: Clock = Clock.systemUTC()
        ): ReviewQueueRepository = ReviewQueueRepository(
            api = api,
            cache = cache,
            channel = channel,
            network = connectivity.online,
            server = server,
            clock = clock
        )
    }
}
