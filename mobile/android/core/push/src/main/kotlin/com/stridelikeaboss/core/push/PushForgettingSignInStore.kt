package com.stridelikeaboss.core.push

import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.TokenPair
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.onEach

/**
 * Keeps the push token to one signed-in session. A sign-in is a new device on
 * the server, so it starts with no token remembered. When [signedIn] says
 * signed out the token goes too: a token store that lost its key clears itself
 * with no refused refresh, and pushes for the last person would keep coming.
 */
public class PushForgettingSignInStore(private val store: SignInStore, private val push: () -> PushRegistration) :
    SignInStore {
    override val signedIn: Flow<Boolean>
        get() = store.signedIn.onEach { signedIn -> if (!signedIn) push().forget() }

    override suspend fun save(pair: TokenPair) {
        push().forget()
        store.save(pair)
        push().registerInBackground()
    }
}
