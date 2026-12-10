package com.stridelikeaboss.app.signin

import android.content.Context
import com.stridelikeaboss.app.network.IoDispatcher
import com.stridelikeaboss.core.auth.AppAuthBrowser
import com.stridelikeaboss.core.auth.KeystoreApprovalKeyMaker
import com.stridelikeaboss.core.auth.OAuthFlow
import com.stridelikeaboss.core.auth.ServerConfig
import com.stridelikeaboss.core.auth.SignInCallbacks
import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.SystemDeviceSecurity
import com.stridelikeaboss.core.network.ApiAppAccess
import com.stridelikeaboss.core.network.ApiTokenExchange
import com.stridelikeaboss.core.network.StrideApi
import dagger.BindsOptionalOf
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import kotlinx.coroutines.CoroutineDispatcher

/** The app's own sign-in: the Keystore key, the browser, the one API client and the token store. */
@Module
@InstallIn(SingletonComponent::class)
internal abstract class SignInModule {
    /** Bound only by a debug build, in its own source set. */
    @BindsOptionalOf
    abstract fun stubSignIn(): StubSignInSource

    companion object {
        @Provides
        fun signInServices(
            @ApplicationContext context: Context,
            server: ServerConfig,
            callbacks: SignInCallbacks,
            store: SignInStore,
            api: StrideApi,
            @IoDispatcher io: CoroutineDispatcher
        ): SignInServices = SignInServices(
            flow = OAuthFlow(
                server = server,
                callbacks = callbacks,
                keys = KeystoreApprovalKeyMaker(context, io),
                exchange = ApiTokenExchange(api),
                store = store
            ),
            access = ApiAppAccess(api),
            signedIn = store.signedIn,
            security = SystemDeviceSecurity(context),
            browser = AppAuthBrowser(),
            web = StrideWeb(server),
            device = { ThisDevice.details(context) }
        )
    }
}
