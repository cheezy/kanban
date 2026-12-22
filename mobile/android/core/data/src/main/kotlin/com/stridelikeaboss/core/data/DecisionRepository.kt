package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.ApiFailure
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import com.stridelikeaboss.core.network.live.LiveState
import com.stridelikeaboss.core.network.live.LiveTopic
import com.stridelikeaboss.core.network.live.LiveUpdate
import com.stridelikeaboss.core.network.live.LiveUpdates
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.filterIsInstance
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map

/**
 * The decisions from `GET /api/me/decisions` and `me:inbox`, kept in the
 * cache. A failure becomes a [DecisionError] here, so no exception of the
 * client's or the cache's reaches a view model.
 */
public class DecisionRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val channel: LiveUpdates,
    private val network: Flow<Boolean>,
    private val server: String,
    private val clock: Clock,
    private val onStored: () -> Unit
) : DecisionSource {
    override suspend fun load(show: (DecisionInbox, Instant) -> Boolean): DecisionLoad {
        val epoch = cache.epoch()
        val fetch: Fetch = apiCall({ Fetch.Answer(api.listMyDecisions()) }) { failure -> Fetch.Failure(failure) }
        return when (fetch) {
            is Fetch.Failure -> DecisionLoad.Failed(fetch.error())

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                if (show(fetch.response.data.toInbox(server), fetchedAt)) keep(fetch.response, epoch, fetchedAt)
                DecisionLoad.Loaded
            }
        }
    }

    override suspend fun cached(): CachedInbox? = try {
        cache.cached(CacheKey.decisions)?.let { kept -> CachedInbox(kept.value.data.toInbox(server), kept.fetchedAt) }
    } catch (_: CacheException) {
        null
    }

    override fun live(): Flow<DecisionInbox> = flow {
        val epoch = cache.epoch()
        val pushes = channel.updates(LiveTopic.INBOX).filterIsInstance<LiveUpdate.Decisions>().map { update ->
            keep(DecisionListResponse(update.decisions), epoch, clock.instant())
            update.decisions.toInbox(server)
        }
        emitAll(pushes)
    }

    override fun reconnects(): Flow<Unit> = channel.state
        .map { state -> state == LiveState.LIVE }
        .distinctUntilChanged()
        .filter { live -> live }
        .drop(1)
        .map { }

    override fun online(): Flow<Boolean> = network

    /** A store refused after a wipe, or by a cache that cannot open now, leaves the screen and [onStored] as they are. */
    private suspend fun keep(response: DecisionListResponse, epoch: CacheEpoch, fetchedAt: Instant) {
        try {
            cache.store(response, CacheKey.decisions, epoch, fetchedAt)
        } catch (_: CacheException) {
            // The answer is shown; only its offline copy is missing.
            return
        }
        onStored()
    }

    private sealed interface Fetch {
        data class Answer(val response: DecisionListResponse) : Fetch

        data class Failure(val failure: ApiFailure) : Fetch {
            fun error(): DecisionError = when (failure) {
                ApiFailure.UNREACHABLE -> DecisionError.UNREACHABLE
                ApiFailure.REFUSED -> DecisionError.REFUSED
            }
        }
    }

    public companion object {
        /**
         * The app's repository over its one API client, cache, live channel
         * and network state, for [server]'s pages. [onStored] hears of a list
         * once the cache holds it, for a reader of the cache elsewhere.
         */
        public fun create(
            api: StrideApi,
            cache: Cache,
            channel: LiveUpdates,
            connectivity: Connectivity,
            server: String,
            onStored: () -> Unit,
            clock: Clock = Clock.systemUTC()
        ): DecisionRepository = DecisionRepository(
            api = api,
            cache = cache,
            channel = channel,
            network = connectivity.online,
            server = server,
            clock = clock,
            onStored = onStored
        )
    }
}
