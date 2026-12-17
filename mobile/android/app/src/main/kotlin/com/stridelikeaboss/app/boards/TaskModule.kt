package com.stridelikeaboss.app.boards

import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.Connectivity
import com.stridelikeaboss.core.data.TaskRepository
import com.stridelikeaboss.core.data.TaskSource
import com.stridelikeaboss.core.network.StrideApi
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.components.ViewModelComponent
import java.time.Clock
import javax.inject.Provider

/**
 * What the task screen reads: one task through the one API client, cache and
 * network state, on NowModule's clock, which the same component provides.
 */
@Module
@InstallIn(ViewModelComponent::class)
internal object TaskModule {
    @Provides
    fun task(
        api: Provider<StrideApi>,
        cache: Provider<Cache>,
        connectivity: Provider<Connectivity>,
        clock: Clock
    ): TaskSource = TaskRepository.create(api.get(), cache.get(), connectivity.get(), clock)
}
