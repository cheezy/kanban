package com.stridelikeaboss.app.auth

import android.content.Context
import com.stridelikeaboss.app.BuildConfig
import com.stridelikeaboss.app.network.IoDispatcher
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.auth.SessionClear
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SignInCallbacks
import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.TokenStore
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.CacheWipingSignInStore
import com.stridelikeaboss.core.push.PushForgettingSignInStore
import com.stridelikeaboss.core.push.PushRegistration
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import javax.inject.Provider
import javax.inject.Singleton
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.flow.Flow

/** The server this build signs in to, the one place a sign-in callback is handed to, and the token store. */
@Module
@InstallIn(SingletonComponent::class)
internal object AuthModule {
    @Provides
    @Singleton
    fun serverConfig(): ServerConfig = ServerConfig.parse(BuildConfig.STRIDE_SERVER_URL, BuildConfig.DEBUG)

    @Provides
    @Singleton
    fun signInCallbacks(server: ServerConfig): SignInCallbacks = SignInCallbacks(server)

    // One store per process: DataStore refuses a second instance on the same file.
    @Provides
    @Singleton
    fun tokenStore(@ApplicationContext context: Context): TokenStore = TokenStore.create(context)

    /** What the API client reads and rotates: the token store, which a test can stand in for. */
    @Provides
    fun sessionTokens(store: TokenStore): SessionTokens = store

    /**
     * Where a sign-in keeps its pair, and what says the device is signed in:
     * the token store again, which empties the cache and forgets the last
     * session's push token before each new pair.
     */
    @Provides
    fun signInStore(store: TokenStore, cache: Cache, push: Provider<PushRegistration>): SignInStore =
        PushForgettingSignInStore(CacheWipingSignInStore(store, cache), push::get)

    /** The token store's own answer, which wipes no cache as it reads signed out. */
    @Provides
    @StoredSignIn
    fun storedSignIn(store: TokenStore): Flow<Boolean> = store.signedIn

    /** What the person's own sign-out clears: the token store again, with the approval key. */
    @Provides
    fun sessionClear(store: TokenStore, @IoDispatcher io: CoroutineDispatcher): SessionClear =
        SessionClear.create(store, io)
}
