package com.stridelikeaboss.app.agents

import com.stridelikeaboss.core.data.AgentRoster
import com.stridelikeaboss.core.data.AgentSource
import com.stridelikeaboss.core.data.CachedRoster
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.toRoster
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's agents for a stub sign-in, from the shared fixtures: it
 * keeps nothing, pushes nothing and is always online, so a stub launch leaves
 * nothing on the device.
 */
internal class StubAgents(private val api: StrideApi, private val clock: Clock) : AgentSource {
    override suspend fun load(show: (AgentRoster, Instant) -> Boolean): DecisionLoad {
        show(api.listMyAgents().data.toRoster(), clock.instant())
        return DecisionLoad.Loaded
    }

    override suspend fun cached(): CachedRoster? = null

    override fun live(): Flow<AgentRoster> = emptyFlow()

    override fun reconnects(): Flow<Unit> = emptyFlow()

    override fun online(): Flow<Boolean> = flowOf(true)
}
