package com.stridelikeaboss.app.agents

import com.stridelikeaboss.core.data.CachedTarget
import com.stridelikeaboss.core.data.TargetDetail
import com.stridelikeaboss.core.data.TargetDetailSource
import com.stridelikeaboss.core.data.TargetLoad
import com.stridelikeaboss.core.data.toTargetDetail
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's target for a stub sign-in, from the shared fixtures: it
 * keeps nothing and is always online, so a stub launch leaves nothing on the
 * device.
 */
internal class StubTargetDetail(private val api: StrideApi, private val clock: Clock) : TargetDetailSource {
    override suspend fun load(targetId: Int, show: (TargetDetail, Instant) -> Boolean): TargetLoad {
        show(api.getMyTarget(targetId).toTargetDetail(), clock.instant())
        return TargetLoad.LOADED
    }

    override suspend fun cached(targetId: Int): CachedTarget? = null

    override fun online(): Flow<Boolean> = flowOf(true)
}
