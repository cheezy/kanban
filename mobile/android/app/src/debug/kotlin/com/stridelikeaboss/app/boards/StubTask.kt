package com.stridelikeaboss.app.boards

import com.stridelikeaboss.core.data.CachedTask
import com.stridelikeaboss.core.data.TaskDetail
import com.stridelikeaboss.core.data.TaskLoad
import com.stridelikeaboss.core.data.TaskSource
import com.stridelikeaboss.core.data.toTaskDetail
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's task for a stub sign-in, from the shared fixtures: it keeps
 * nothing and is always online, so a stub launch leaves nothing on the
 * device.
 */
internal class StubTask(private val api: StrideApi, private val clock: Clock) : TaskSource {
    override suspend fun load(taskId: Int, show: (TaskDetail, Instant) -> Boolean): TaskLoad {
        show(api.getMyTask(taskId).toTaskDetail(), clock.instant())
        return TaskLoad.Loaded
    }

    override suspend fun cached(taskId: Int): CachedTask? = null

    override fun online(): Flow<Boolean> = flowOf(true)
}
