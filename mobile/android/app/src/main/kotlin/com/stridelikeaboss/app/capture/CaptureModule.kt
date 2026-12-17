package com.stridelikeaboss.app.capture

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.CaptureRepository
import com.stridelikeaboss.core.data.CaptureSource
import com.stridelikeaboss.core.data.Connectivity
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
 * A debug build's stub of the boards and saves New task uses, from the
 * fixtures the stub sign-in answers from. A release build binds none.
 */
internal fun interface StubCaptureSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun capture(mode: String?): CaptureSource?
}

/**
 * What New task reads and writes: the boards and the save through the one
 * API client, cache and network state, on NowModule's clock, or a debug
 * build's stub when the launch names one.
 */
@Module
@InstallIn(ViewModelComponent::class)
internal abstract class CaptureModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubCapture(): StubCaptureSource

    companion object {
        @Provides
        fun capture(
            stub: Optional<StubCaptureSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>,
            connectivity: Provider<Connectivity>,
            clock: Clock
        ): CaptureSource = stub.getOrNull()?.capture(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: CaptureRepository.create(api.get(), cache.get(), connectivity.get(), clock)
    }
}
