package com.stridelikeaboss.app.network

import com.stridelikeaboss.app.BuildConfig
import com.stridelikeaboss.app.update.PlayStoreLink
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import com.stridelikeaboss.core.network.SessionCleanup
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.live.LiveChannel
import com.stridelikeaboss.core.network.live.LiveLifecycle
import dagger.Binds
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent
import dagger.multibindings.Multibinds
import javax.inject.Qualifier
import javax.inject.Singleton
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers

/**
 * The API client's blocking calls: a view of Dispatchers.IO limited to
 * [NetworkModule.CLIENT_THREADS] threads. TokenStore's DataStore stays on
 * Dispatchers.IO itself, so it still finds a thread while every client thread
 * waits on a refresh.
 */
@Qualifier
@Retention(AnnotationRetention.BINARY)
internal annotation class IoDispatcher

/**
 * The process's one API client and one live channel: one client means one
 * refresh at a time, and the server revokes a device whose refresh token is
 * used twice (design §7.1); one channel means one socket carrying both live
 * topics, which the shell drives through [LiveLifecycle].
 */
@Module
@InstallIn(SingletonComponent::class)
internal abstract class NetworkModule {
    /**
     * What a refused refresh clears besides the tokens: each store that keeps
     * signed-in data binds its cleanup into this set, as the cache does in
     * DataModule.
     */
    @Multibinds
    abstract fun sessionCleanups(): Set<SessionCleanup>

    /** The one live channel, which the shell starts and stops through this. */
    @Binds
    abstract fun liveLifecycle(channel: LiveChannel): LiveLifecycle

    companion object {
        @Provides
        @Singleton
        @IoDispatcher
        fun io(): CoroutineDispatcher {
            // lesson-ok: the one place it is named; classes inject it
            return Dispatchers.IO.limitedParallelism(CLIENT_THREADS)
        }

        @Provides
        @Singleton
        fun appUpdateState(): AppUpdateState = AppUpdateState(PlayStoreLink::link)

        @Provides
        @Singleton
        fun strideApi(
            server: ServerConfig,
            tokens: SessionTokens,
            update: AppUpdateState,
            cleanups: Set<@JvmSuppressWildcards SessionCleanup>,
            @IoDispatcher io: CoroutineDispatcher
        ): StrideApi = ApiClient.create(
            baseUrl = server.origin,
            version = AppVersion.of(BuildConfig.VERSION_NAME, BuildConfig.VERSION_CODE.toLong()),
            tokens = tokens,
            update = update,
            cleanups = cleanups,
            io = io
        )

        /**
         * The process's one live socket, asking [api] for each connect's token.
         * It is no SessionCleanup, since the client it asks would then need
         * it: a refused refresh reaches it as a refused socket token instead.
         */
        @Provides
        @Singleton
        fun liveChannel(api: StrideApi, server: ServerConfig): LiveChannel = LiveChannel.create(api, server.origin)

        /**
         * Dispatchers.IO's own default: the generated client calls OkHttp's
         * blocking execute(), so this caps the client's blocking threads.
         */
        internal const val CLIENT_THREADS = 64
    }
}
