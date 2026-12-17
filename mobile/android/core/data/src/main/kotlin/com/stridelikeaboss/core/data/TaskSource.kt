package com.stridelikeaboss.core.data

import java.time.Instant
import kotlinx.coroutines.flow.Flow

/**
 * One task, from the server and the cache; [TaskRepository] is the app's,
 * and tests pass a fake.
 */
public interface TaskSource {
    /**
     * Fetches the task [taskId] and hands it to [show], which says whether
     * the screen showed it; only a task it showed is cached.
     */
    public suspend fun load(taskId: Int, show: (TaskDetail, Instant) -> Boolean): TaskLoad

    /** What the cache kept of the task [taskId], or null when it holds nothing it can read. */
    public suspend fun cached(taskId: Int): CachedTask?

    /** Whether the device has a network now, then its changes. */
    public fun online(): Flow<Boolean>
}

/** How a [TaskSource.load] ended. */
public sealed interface TaskLoad {
    /** The server answered, and the answer went to `show`. */
    public data object Loaded : TaskLoad

    /** The task is no longer on the person's boards (a 404); the cache forgot it. */
    public data object Gone : TaskLoad

    /** No answer the screen can use came. */
    public data object Failed : TaskLoad
}
