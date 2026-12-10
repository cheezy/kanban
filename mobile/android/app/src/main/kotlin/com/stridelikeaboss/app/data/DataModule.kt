package com.stridelikeaboss.app.data

import android.content.Context
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.CacheCleanup
import com.stridelikeaboss.core.data.Connectivity
import com.stridelikeaboss.core.network.SessionCleanup
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import dagger.multibindings.IntoSet
import javax.inject.Qualifier
import javax.inject.Singleton
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers

/**
 * The cache's queries: one thread of Dispatchers.IO, apart from the API
 * client's threads, which can all wait on a refresh that wipes the cache.
 */
@Qualifier
@Retention(AnnotationRetention.BINARY)
internal annotation class CacheDispatcher

/** The one cache, which a refused refresh wipes, and the network state. */
@Module
@InstallIn(SingletonComponent::class)
internal object DataModule {
    @Provides
    @Singleton
    @CacheDispatcher
    fun cacheDispatcher(): CoroutineDispatcher {
        // lesson-ok: the one place it is named; the cache injects it
        return Dispatchers.IO.limitedParallelism(1)
    }

    @Provides
    @Singleton
    fun cache(@ApplicationContext context: Context, @CacheDispatcher dispatcher: CoroutineDispatcher): Cache =
        Cache.create(context, dispatcher)

    @Provides
    @IntoSet
    fun cacheCleanup(cache: Cache): SessionCleanup = CacheCleanup(cache)

    @Provides
    @Singleton
    fun connectivity(@ApplicationContext context: Context): Connectivity = Connectivity.create(context)
}
