package com.stridelikeaboss.app.now

import com.stridelikeaboss.core.data.CachedInbox
import com.stridelikeaboss.core.data.DecisionInbox
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.toInbox
import com.stridelikeaboss.core.network.StrideApi
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flowOf

/**
 * A debug build's decisions for a stub sign-in, from the shared fixtures: it
 * keeps nothing, pushes nothing and is always online, so a stub launch leaves
 * nothing on the device.
 */
internal class StubDecisions(private val api: StrideApi, private val server: String, private val clock: Clock) :
    DecisionSource {
    override suspend fun load(show: (DecisionInbox, Instant) -> Boolean): DecisionLoad {
        show(api.listMyDecisions().data.toInbox(server), clock.instant())
        return DecisionLoad.Loaded
    }

    override suspend fun cached(): CachedInbox? = null

    override fun live(): Flow<DecisionInbox> = emptyFlow()

    override fun reconnects(): Flow<Unit> = emptyFlow()

    override fun online(): Flow<Boolean> = flowOf(true)
}
