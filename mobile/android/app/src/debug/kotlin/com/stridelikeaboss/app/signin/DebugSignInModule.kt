package com.stridelikeaboss.app.signin

import com.stridelikeaboss.core.auth.ServerConfig
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent

/** Gives a debug build its stub sign-in. A release build has no such source set, so it binds none. */
@Module
@InstallIn(SingletonComponent::class)
internal object DebugSignInModule {
    @Provides
    fun stubSignIn(server: ServerConfig): StubSignInSource =
        StubSignInSource { mode -> StubSignIn.named(mode)?.services(server) }
}
