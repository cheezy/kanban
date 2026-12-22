package com.stridelikeaboss.app.route

import androidx.lifecycle.SavedStateHandle
import com.stridelikeaboss.app.signin.SignInViewModel
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.PageCheckRepository
import com.stridelikeaboss.core.data.PageCheckSource
import com.stridelikeaboss.core.network.StrideApi
import dagger.BindsOptionalOf
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.components.ViewModelComponent
import java.util.Optional
import javax.inject.Provider
import kotlin.jvm.optionals.getOrNull

/**
 * A debug build's stub of the check a route makes, from the fixtures the stub
 * sign-in answers from. A release build binds none.
 */
internal fun interface StubPageCheckSource {
    /** The stub for the sign-in stub named [mode], or null when [mode] names none. */
    fun pages(mode: String?): PageCheckSource?
}

/** What a route is checked with: the one API client and cache, or a debug build's stub when the launch names one. */
@Module
@InstallIn(ViewModelComponent::class)
internal abstract class PageCheckModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubPages(): StubPageCheckSource

    companion object {
        @Provides
        fun pages(
            stub: Optional<StubPageCheckSource>,
            launch: SavedStateHandle,
            api: Provider<StrideApi>,
            cache: Provider<Cache>
        ): PageCheckSource = stub.getOrNull()?.pages(launch.get<String>(SignInViewModel.STUB_EXTRA))
            ?: PageCheckRepository.create(api.get(), cache.get())
    }
}
