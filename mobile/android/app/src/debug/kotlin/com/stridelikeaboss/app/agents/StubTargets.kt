package com.stridelikeaboss.app.agents

import com.stridelikeaboss.core.data.CachedTargets
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.Target
import com.stridelikeaboss.core.data.TargetSource
import com.stridelikeaboss.core.data.toTargets
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's targets for a stub sign-in, from the shared fixtures: it
 * keeps nothing and is always online, so a stub launch leaves nothing on the
 * device.
 */
internal class StubTargets(private val api: StrideApi, private val clock: Clock) : TargetSource {
    override suspend fun load(show: (List<Target>, Instant) -> Boolean): DecisionLoad {
        show(api.listMyTargets().toTargets(), clock.instant())
        return DecisionLoad.Loaded
    }

    override suspend fun cached(): CachedTargets? = null

    override fun online(): Flow<Boolean> = flowOf(true)
}
