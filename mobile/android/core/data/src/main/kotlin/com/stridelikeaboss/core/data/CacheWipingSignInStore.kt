package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.auth.TokenStoreException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.onEach

/**
 * Keeps the cache to one signed-in session. Every sign-in starts with an
 * empty cache, so whoever signs in next, the same person or another, never
 * reads what the last session cached; when the cache cannot be wiped the pair
 * is not saved and the sign-in fails. Each time [signedIn] says signed out, as
 * at a launch that starts signed out, the cache is wiped too, so what a failed
 * sign-out left behind does not stay until the next sign-in.
 */
public class CacheWipingSignInStore(private val store: SignInStore, private val cache: Cache) : SignInStore {
    override val signedIn: Flow<Boolean>
        get() = store.signedIn.onEach { signedIn -> if (!signedIn) wipeSignedOut() }

    override suspend fun save(pair: TokenPair) {
        try {
            cache.wipe()
        } catch (e: CacheException.Unavailable) {
            throw TokenStoreException(e)
        }
        store.save(pair)
    }

    private suspend fun wipeSignedOut() {
        try {
            cache.wipe()
        } catch (_: CacheException.Unavailable) {
            // Still signed out: the wipe owes a scrub, and the next sign-in
            // saves nothing until a wipe passes.
        }
    }
}
