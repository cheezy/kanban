package com.stridelikeaboss.core.auth

import kotlinx.coroutines.flow.Flow

/**
 * What the sign-in needs from the token store: whether the device is signed
 * in, and where a new pair goes. [TokenStore] is the app's one; tests and the
 * debug stub sign-in pass one in memory.
 */
public interface SignInStore {
    /**
     * Whether a pair is stored: the current answer first, then each change.
     * It fails with [TokenStoreException] when the store can't be read just
     * now, which is not a sign-out; collecting again reads it again.
     */
    public val signedIn: Flow<Boolean>

    /**
     * Stores [pair] after a sign-in, replacing any pair stored before. It
     * fails with [TokenStoreException] when the store can't be written.
     */
    public suspend fun save(pair: TokenPair)
}
