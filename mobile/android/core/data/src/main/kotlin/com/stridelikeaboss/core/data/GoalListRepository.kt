package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.ApiFailure
import com.stridelikeaboss.core.network.GoalFilter
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.MeGoalListResponse
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * The goals from `GET /api/me/goals`, which filters and pages them, with each
 * filter's first page kept in the cache. A failure becomes a [DecisionError]
 * here, so no exception of the client's or the cache's reaches a view model.
 */
public class GoalListRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val network: Flow<Boolean>,
    private val clock: Clock
) : GoalListSource {
    override suspend fun load(filter: GoalsFilter, page: Int, show: (GoalPage, Instant) -> Boolean): DecisionLoad {
        val epoch = cache.epoch()
        val fetch: Fetch =
            apiCall({ Fetch.Answer(api.listMyGoals(filter.wire(), page)) }) { failure -> Fetch.Failure(failure) }
        return when (fetch) {
            is Fetch.Failure -> DecisionLoad.Failed(fetch.error())

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                val shown = show(fetch.response.toGoalPage(), fetchedAt)
                if (shown && page == FIRST_PAGE) keep(filter, fetch.response, epoch, fetchedAt)
                DecisionLoad.Loaded
            }
        }
    }

    override suspend fun cached(filter: GoalsFilter): CachedGoalPage? = try {
        cache.cached(CacheKey.goals(filter.wire()))?.let { kept ->
            CachedGoalPage(kept.value.toGoalPage(), kept.fetchedAt)
        }
    } catch (_: CacheException) {
        null
    }

    override fun online(): Flow<Boolean> = network

    /** A store refused after a wipe, or by a cache that cannot open now, leaves the screen as it is. */
    private suspend fun keep(filter: GoalsFilter, response: MeGoalListResponse, epoch: CacheEpoch, fetchedAt: Instant) {
        try {
            cache.store(response, CacheKey.goals(filter.wire()), epoch, fetchedAt)
        } catch (_: CacheException) {
            // The answer is shown; only its offline copy is missing.
        }
    }

    private fun GoalsFilter.wire(): GoalFilter = when (this) {
        GoalsFilter.OPEN -> GoalFilter.Open
        GoalsFilter.DONE -> GoalFilter.Done
        GoalsFilter.NO_TARGET -> GoalFilter.NoTarget
    }

    private sealed interface Fetch {
        data class Answer(val response: MeGoalListResponse) : Fetch

        data class Failure(val failure: ApiFailure) : Fetch {
            fun error(): DecisionError = when (failure) {
                ApiFailure.UNREACHABLE -> DecisionError.UNREACHABLE
                ApiFailure.REFUSED -> DecisionError.REFUSED
            }
        }
    }

    public companion object {
        private const val FIRST_PAGE = 1

        /** The app's repository over its one API client, cache and network state. */
        public fun create(
            api: StrideApi,
            cache: Cache,
            connectivity: Connectivity,
            clock: Clock = Clock.systemUTC()
        ): GoalListRepository =
            GoalListRepository(api = api, cache = cache, network = connectivity.online, clock = clock)
    }
}
