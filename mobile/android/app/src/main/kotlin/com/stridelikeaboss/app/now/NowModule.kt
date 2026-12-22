package com.stridelikeaboss.app.now

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.Connectivity
import com.stridelikeaboss.core.data.DecisionRepository
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.TaskActionRepository
import com.stridelikeaboss.core.data.TaskActions
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.live.LiveChannel
import com.stridelikeaboss.core.push.WidgetRefresher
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
 * A debug build's stub of the decisions Now reads, from the fixtures the stub
 * sign-in answers from. A release build binds none.
 */
internal fun interface StubDecisionSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun decisions(mode: String?): DecisionSource?
}

/**
 * A debug build's stub of the moves, replies and attempts Now's cards send,
 * answered from the fixtures. A release build binds none.
 */
internal fun interface StubTaskActionSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun actions(mode: String?): TaskActions?
}

/**
 * What Now reads and sends: through the one API client, cache and live
 * channel, or a debug build's stubs when the launch names one.
 */
@Module
@InstallIn(ViewModelComponent::class)
internal abstract class NowModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubDecisions(): StubDecisionSource

    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubTaskActions(): StubTaskActionSource

    companion object {
        @Provides
        fun taskActions(
            stub: Optional<StubTaskActionSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>
        ): TaskActions = stub.getOrNull()?.actions(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: TaskActionRepository.create(api.get())

        @Provides
        fun clock(): Clock = Clock.systemUTC()

        @Provides
        fun decisions(
            stub: Optional<StubDecisionSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            channel: Provider<LiveChannel>,
            connectivity: Provider<Connectivity>,
            server: ServerConfig,
            widgets: WidgetRefresher
        ): DecisionSource = stub.getOrNull()?.decisions(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: DecisionRepository.create(
                api = api.get(),
                cache = cache.get(),
                channel = channel.get(),
                connectivity = connectivity.get(),
                server = server.origin,
                onStored = widgets::refresh
            )
    }
}
