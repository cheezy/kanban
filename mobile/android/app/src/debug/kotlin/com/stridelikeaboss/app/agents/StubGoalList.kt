package com.stridelikeaboss.app.agents

import com.stridelikeaboss.core.data.CachedGoalPage
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.GoalListSource
import com.stridelikeaboss.core.data.GoalPage
import com.stridelikeaboss.core.data.GoalsFilter
import com.stridelikeaboss.core.data.toGoalPage
import com.stridelikeaboss.core.network.GoalFilter
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's goals for a stub sign-in, from the shared fixtures: the one
 * fixture page answers every filter, nothing is kept and it is always online,
 * so a stub launch leaves nothing on the device.
 */
internal class StubGoalList(private val api: StrideApi, private val clock: Clock) : GoalListSource {
    override suspend fun load(filter: GoalsFilter, page: Int, show: (GoalPage, Instant) -> Boolean): DecisionLoad {
        show(api.listMyGoals(GoalFilter.Open, page).toGoalPage(), clock.instant())
        return DecisionLoad.Loaded
    }

    override suspend fun cached(filter: GoalsFilter): CachedGoalPage? = null

    override fun online(): Flow<Boolean> = flowOf(true)
}
