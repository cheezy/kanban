package com.stridelikeaboss.app.auth

import com.stridelikeaboss.app.BuildConfig
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.auth.SignInCallbacks
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent
import javax.inject.Singleton

/** The server this build signs in to, and the one place a sign-in callback is handed to. */
@Module
@InstallIn(SingletonComponent::class)
internal object AuthModule {
    @Provides
    @Singleton
    fun serverConfig(): ServerConfig = ServerConfig.parse(BuildConfig.STRIDE_SERVER_URL, BuildConfig.DEBUG)

    @Provides
    @Singleton
    fun signInCallbacks(server: ServerConfig): SignInCallbacks = SignInCallbacks(server)
}
