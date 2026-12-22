package com.stridelikeaboss.app.agents

import com.stridelikeaboss.core.data.CachedGoal
import com.stridelikeaboss.core.data.GoalDetail
import com.stridelikeaboss.core.data.GoalDetailSource
import com.stridelikeaboss.core.data.GoalLoad
import com.stridelikeaboss.core.data.toGoalDetail
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's goal for a stub sign-in, from the shared fixtures: it keeps
 * nothing and is always online, so a stub launch leaves nothing on the
 * device.
 */
internal class StubGoalDetail(private val api: StrideApi, private val clock: Clock) : GoalDetailSource {
    override suspend fun load(goalId: Int, show: (GoalDetail, Instant) -> Boolean): GoalLoad {
        show(api.getMyGoal(goalId).toGoalDetail(), clock.instant())
        return GoalLoad.LOADED
    }

    override suspend fun cached(goalId: Int): CachedGoal? = null

    override fun online(): Flow<Boolean> = flowOf(true)
}
