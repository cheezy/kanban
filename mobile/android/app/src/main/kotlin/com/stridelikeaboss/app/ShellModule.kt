package com.stridelikeaboss.app

import com.stridelikeaboss.core.network.ApiShellSummary
import com.stridelikeaboss.core.network.ShellSummarySource
import com.stridelikeaboss.core.network.StrideApi
import dagger.BindsOptionalOf
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent

/** What the shell reads from the server: the person and the decisions waiting on them, through the one API client. */
@Module
@InstallIn(SingletonComponent::class)
internal abstract class ShellModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubShell(): StubShellSource

    companion object {
        @Provides
        fun shellSummary(api: StrideApi): ShellSummarySource = ApiShellSummary(api)
    }
}
