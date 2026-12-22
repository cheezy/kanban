package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.MeGoalDetailResponse
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * A goal from `GET /api/me/goals/:id`, kept in the cache with the last goals
 * opened. A 404 forgets the cached copy before it says [GoalLoad.GONE], so an
 * archived goal never reopens offline; any other failure is [GoalLoad.FAILED].
 */
public class GoalDetailRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val network: Flow<Boolean>,
    private val clock: Clock
) : GoalDetailSource {
    override suspend fun load(goalId: Int, show: (GoalDetail, Instant) -> Boolean): GoalLoad {
        val epoch = cache.epoch()
        val fetch: Fetch = apiCall(
            { Fetch.Answer(api.getMyGoal(goalId)) },
            { refused -> if (refused.status == NOT_FOUND) Fetch.Gone else Fetch.Failure }
        ) { Fetch.Failure }
        return when (fetch) {
            Fetch.Failure -> GoalLoad.FAILED

            Fetch.Gone -> {
                forget(goalId)
                GoalLoad.GONE
            }

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                if (show(fetch.response.toGoalDetail(), fetchedAt)) keep(goalId, fetch.response, epoch, fetchedAt)
                GoalLoad.LOADED
            }
        }
    }

    override suspend fun cached(goalId: Int): CachedGoal? = try {
        cache.cached(CacheKey.goal(goalId))?.let { kept ->
            CachedGoal(kept.value.toGoalDetail(), kept.fetchedAt)
        }
    } catch (_: CacheException) {
        null
    }

    override fun online(): Flow<Boolean> = network

    /** A store refused after a wipe or a 404, or by a cache that cannot open now, leaves the screen as it is. */
    private suspend fun keep(goalId: Int, response: MeGoalDetailResponse, epoch: CacheEpoch, fetchedAt: Instant) {
        try {
            cache.store(response, CacheKey.goal(goalId), epoch, fetchedAt)
        } catch (_: CacheException) {
            // The answer is shown; only its offline copy is missing.
        }
    }

    /** A cache that cannot open now owes the removal, and reads the copy as missing until then. */
    private suspend fun forget(goalId: Int) {
        try {
            cache.forgetGoal(goalId)
        } catch (_: CacheException) {
            // The 404 shows all the same.
        }
    }

    private sealed interface Fetch {
        data class Answer(val response: MeGoalDetailResponse) : Fetch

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
        ): GoalDetailRepository =
            GoalDetailRepository(api = api, cache = cache, network = connectivity.online, clock = clock)
    }
}
