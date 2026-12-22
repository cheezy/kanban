package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.MeTargetDetailResponse
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * A target from `GET /api/me/targets/:id`, kept in the cache with the last
 * targets opened, whether the person owns it or only views it. A 404 forgets
 * the cached copy before it says [TargetLoad.GONE], so it never reopens
 * offline; any other failure is [TargetLoad.FAILED].
 */
public class TargetDetailRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val network: Flow<Boolean>,
    private val clock: Clock
) : TargetDetailSource {
    override suspend fun load(targetId: Int, show: (TargetDetail, Instant) -> Boolean): TargetLoad {
        val epoch = cache.epoch()
        val fetch: Fetch = apiCall(
            { Fetch.Answer(api.getMyTarget(targetId)) },
            { refused -> if (refused.status == NOT_FOUND) Fetch.Gone else Fetch.Failure }
        ) { Fetch.Failure }
        return when (fetch) {
            Fetch.Failure -> TargetLoad.FAILED

            Fetch.Gone -> {
                forget(targetId)
                TargetLoad.GONE
            }

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                if (show(fetch.response.toTargetDetail(), fetchedAt)) keep(targetId, fetch.response, epoch, fetchedAt)
                TargetLoad.LOADED
            }
        }
    }

    override suspend fun cached(targetId: Int): CachedTarget? = try {
        cache.cached(CacheKey.target(targetId))?.let { kept ->
            CachedTarget(kept.value.toTargetDetail(), kept.fetchedAt)
        }
    } catch (_: CacheException) {
        null
    }

    override fun online(): Flow<Boolean> = network

    /** A store refused after a wipe or a 404, or by a cache that cannot open now, leaves the screen as it is. */
    private suspend fun keep(targetId: Int, response: MeTargetDetailResponse, epoch: CacheEpoch, fetchedAt: Instant) {
        try {
            cache.store(response, CacheKey.target(targetId), epoch, fetchedAt)
        } catch (_: CacheException) {
            // The answer is shown; only its offline copy is missing.
        }
    }

    /** A cache that cannot open now owes the removal, and reads the copy as missing until then. */
    private suspend fun forget(targetId: Int) {
        try {
            cache.forgetTarget(targetId)
        } catch (_: CacheException) {
            // The 404 shows all the same.
        }
    }

    private sealed interface Fetch {
        data class Answer(val response: MeTargetDetailResponse) : Fetch

        data object Gone : Fetch

        data object Failure : Fetch
    }

    public companion object {
        private const val NOT_FOUND = 404

        /** The app's repository over its one API client, cache and network state. */
        public fun create(
            api: StrideApi,
            cache: Cache,
            connectivity: Connectivity,
            clock: Clock = Clock.systemUTC()
        ): TargetDetailRepository =
            TargetDetailRepository(api = api, cache = cache, network = connectivity.online, clock = clock)
    }
}
