package com.stridelikeaboss.app

import com.stridelikeaboss.core.network.ApiShellSummary
import com.stridelikeaboss.core.network.DeviceZone
import com.stridelikeaboss.core.network.ShellSummarySource
import com.stridelikeaboss.core.network.StrideApi
import dagger.BindsOptionalOf
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent
import java.util.TimeZone

/** What the shell reads from the server: the person and the decisions waiting on them, through the one API client. */
@Module
@InstallIn(SingletonComponent::class)
internal abstract class ShellModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubShell(): StubShellSource

    companion object {
        /** The shell loads it at a launch and on each return to the front, when the device may be in a new time zone. */
        @Provides
        fun shellSummary(api: StrideApi): ShellSummarySource {
            val zone = DeviceZone(api) { TimeZone.getDefault().id }
            return object : ShellSummarySource by ApiShellSummary(api) {
                override suspend fun tellZone() = zone.tell()
            }
        }
    }
}
