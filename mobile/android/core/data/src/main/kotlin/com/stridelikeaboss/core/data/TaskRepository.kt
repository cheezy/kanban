package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.MeTaskDetailResponse
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * A task from `GET /api/me/tasks/:id`, kept in the cache with the last tasks
 * opened. A 404 forgets the cached copy, so it never reopens offline; any
 * other failure is [TaskLoad.Failed], so nothing of the client's reaches a view model.
 */
public class TaskRepository internal constructor(
    private val api: StrideApi,
    private val cache: Cache,
    private val network: Flow<Boolean>,
    private val clock: Clock
) : TaskSource {
    override suspend fun load(taskId: Int, show: (TaskDetail, Instant) -> Boolean): TaskLoad {
        val epoch = cache.epoch()
        val fetch: Fetch = apiCall(
            { Fetch.Answer(api.getMyTask(taskId)) },
            { refused -> if (refused.status == NOT_FOUND) Fetch.Gone else Fetch.Failure }
        ) { Fetch.Failure }
        return when (fetch) {
            Fetch.Failure -> TaskLoad.Failed

            Fetch.Gone -> {
                forget(taskId)
                TaskLoad.Gone
            }

            is Fetch.Answer -> {
                val fetchedAt = clock.instant()
                if (show(fetch.response.toTaskDetail(), fetchedAt)) keep(taskId, fetch.response, epoch, fetchedAt)
                TaskLoad.Loaded
            }
        }
    }

    override suspend fun cached(taskId: Int): CachedTask? = try {
        cache.cached(CacheKey.task(taskId))?.let { kept -> CachedTask(kept.value.toTaskDetail(), kept.fetchedAt) }
    } catch (_: CacheException) {
        null
    }

    override fun online(): Flow<Boolean> = network

    /** A store refused after a wipe or a 404, or by a cache that cannot open now, leaves the screen as it is. */
    private suspend fun keep(taskId: Int, response: MeTaskDetailResponse, epoch: CacheEpoch, fetchedAt: Instant) {
        try {
            cache.store(response, CacheKey.task(taskId), epoch, fetchedAt)
        } catch (_: CacheException) {
            // The answer is shown; only its offline copy is missing.
        }
    }

    /** A cache that cannot open now still refuses a late copy; the row goes with the next wipe. */
    private suspend fun forget(taskId: Int) {
        try {
            cache.forgetTask(taskId)
        } catch (_: CacheException) {
            // The 404 shows all the same.
        }
    }

    private sealed interface Fetch {
        data class Answer(val response: MeTaskDetailResponse) : Fetch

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
        ): TaskRepository = TaskRepository(api = api, cache = cache, network = connectivity.online, clock = clock)
    }
}
