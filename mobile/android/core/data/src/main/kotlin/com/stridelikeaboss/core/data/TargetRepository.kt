package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.ApiFailure
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.MeTargetListResponse
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * The targets from `GET /api/me/targets`, kept in the cache. A failure becomes
 * a [DecisionError] here, so no exception of the client's or the cache's
 * reaches a view model.
 */
public class TargetRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val network: Flow<Boolean>,
    private val clock: Clock
) : TargetSource {
    override suspend fun load(show: (List<Target>, Instant) -> Boolean): DecisionLoad {
        val epoch = cache.epoch()
        val fetch: Fetch = apiCall({ Fetch.Answer(api.listMyTargets()) }) { failure -> Fetch.Failure(failure) }
        return when (fetch) {
            is Fetch.Failure -> DecisionLoad.Failed(fetch.error())

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                if (show(fetch.response.toTargets(), fetchedAt)) keep(fetch.response, epoch, fetchedAt)
                DecisionLoad.Loaded
            }
        }
    }

    override suspend fun cached(): CachedTargets? = try {
        cache.cached(CacheKey.targets)?.let { kept -> CachedTargets(kept.value.toTargets(), kept.fetchedAt) }
    } catch (_: CacheException) {
        null
    }

    override fun online(): Flow<Boolean> = network

    /** A store refused after a wipe, or by a cache that cannot open now, leaves the screen as it is. */
    private suspend fun keep(response: MeTargetListResponse, epoch: CacheEpoch, fetchedAt: Instant) {
        try {
            cache.store(response, CacheKey.targets, epoch, fetchedAt)
        } catch (_: CacheException) {
            // The answer is shown; only its offline copy is missing.
        }
    }

    private sealed interface Fetch {
        data class Answer(val response: MeTargetListResponse) : Fetch

        data class Failure(val failure: ApiFailure) : Fetch {
            fun error(): DecisionError = when (failure) {
                ApiFailure.UNREACHABLE -> DecisionError.UNREACHABLE
                ApiFailure.REFUSED -> DecisionError.REFUSED
            }
        }
    }

    public companion object {
        /** The app's repository over its one API client, cache and network state. */
        public fun create(
            api: StrideApi,
            cache: Cache,
            connectivity: Connectivity,
            clock: Clock = Clock.systemUTC()
        ): TargetRepository = TargetRepository(api = api, cache = cache, network = connectivity.online, clock = clock)
    }
}
