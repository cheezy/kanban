package com.stridelikeaboss.app.boards

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.Connectivity
import com.stridelikeaboss.core.data.TaskRepository
import com.stridelikeaboss.core.data.TaskSource
import com.stridelikeaboss.core.network.StrideApi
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
 * A debug build's stub of the task the task screen reads, from the fixtures
 * the stub sign-in answers from. A release build binds none.
 */
internal fun interface StubTaskSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun task(mode: String?): TaskSource?
}

/**
 * What the task screen reads: one task through the one API client, cache and
 * network state, on NowModule's clock, or a debug build's stub when the launch
 * names one.
 */
@Module
@InstallIn(ViewModelComponent::class)
internal abstract class TaskModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubTask(): StubTaskSource

    companion object {
        @Provides
        fun task(
            stub: Optional<StubTaskSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            connectivity: Provider<Connectivity>,
            clock: Clock
        ): TaskSource = stub.getOrNull()?.task(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: TaskRepository.create(api.get(), cache.get(), connectivity.get(), clock)
    }
}
