package com.stridelikeaboss.app.agents

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.data.AgentRepository
import com.stridelikeaboss.core.data.AgentSource
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.Connectivity
import com.stridelikeaboss.core.data.GoalDetailRepository
import com.stridelikeaboss.core.data.GoalDetailSource
import com.stridelikeaboss.core.data.GoalListRepository
import com.stridelikeaboss.core.data.GoalListSource
import com.stridelikeaboss.core.data.TargetDetailRepository
import com.stridelikeaboss.core.data.TargetDetailSource
import com.stridelikeaboss.core.data.TargetRepository
import com.stridelikeaboss.core.data.TargetSource
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.live.LiveChannel
import dagger.BindsOptionalOf
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.components.ViewModelComponent
import java.time.Clock
import java.util.Optional
import javax.inject.Provider
import kotlin.jvm.optionals.getOrNull

/**
 * A debug build's stub of the agents the Agents tab reads, from the fixtures
 * the stub sign-in answers from. A release build binds none.
 */
internal fun interface StubAgentSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun agents(mode: String?): AgentSource?
}

/**
 * A debug build's stub of the targets the Agents tab's Targets side reads,
 * from the same fixtures. A release build binds none.
 */
internal fun interface StubTargetSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun targets(mode: String?): TargetSource?
}

/** A debug build's stub of one target, from the same fixtures. A release build binds none. */
internal fun interface StubTargetDetailSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun target(mode: String?): TargetDetailSource?
}

/** A debug build's stub of the goals the Goals side reads, from the same fixtures. A release build binds none. */
internal fun interface StubGoalListSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun goals(mode: String?): GoalListSource?
}

/** A debug build's stub of one goal, from the same fixtures. A release build binds none. */
internal fun interface StubGoalDetailSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun goal(mode: String?): GoalDetailSource?
}

/**
 * What the Agents tab reads: the roster through the one API client, cache and
 * live channel, on NowModule's clock, or a debug build's stub when the launch
 * names one.
 */
@Module
@InstallIn(ViewModelComponent::class)
internal abstract class AgentsModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubAgents(): StubAgentSource

    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubTargets(): StubTargetSource

    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubTarget(): StubTargetDetailSource

    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubGoals(): StubGoalListSource

    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubGoal(): StubGoalDetailSource

    companion object {
        @Provides
        fun agents(
            stub: Optional<StubAgentSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            channel: Provider<LiveChannel>,
            connectivity: Provider<Connectivity>,
            clock: Clock
        ): AgentSource = stub.getOrNull()?.agents(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: AgentRepository.create(api.get(), cache.get(), channel.get(), connectivity.get(), clock)

        @Provides
        fun targets(
            stub: Optional<StubTargetSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            connectivity: Provider<Connectivity>,
            clock: Clock
        ): TargetSource = stub.getOrNull()?.targets(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: TargetRepository.create(api.get(), cache.get(), connectivity.get(), clock)

        @Provides
        fun target(
            stub: Optional<StubTargetDetailSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            connectivity: Provider<Connectivity>,
            clock: Clock
        ): TargetDetailSource = stub.getOrNull()?.target(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: TargetDetailRepository.create(api.get(), cache.get(), connectivity.get(), clock)

        @Provides
        fun goals(
            stub: Optional<StubGoalListSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            connectivity: Provider<Connectivity>,
            clock: Clock
        ): GoalListSource = stub.getOrNull()?.goals(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: GoalListRepository.create(api.get(), cache.get(), connectivity.get(), clock)

        @Provides
        fun goal(
            stub: Optional<StubGoalDetailSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            connectivity: Provider<Connectivity>,
            clock: Clock
        ): GoalDetailSource = stub.getOrNull()?.goal(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: GoalDetailRepository.create(api.get(), cache.get(), connectivity.get(), clock)
    }
}
