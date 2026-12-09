package com.stridelikeaboss.core.auth

/**
 * What the API client needs from the token store: the stored pair, a refresh's
 * rotation and a refused refresh's clear. [TokenStore] is the app's one, and tests
 * pass a fake. Each call fails with [TokenStoreException] when the store can't
 * be read or written just now, which is not a sign-out.
 */
public interface SessionTokens {
    /** The stored pair, or null when signed out. */
    public suspend fun read(): TokenPair?

    /**
     * Replaces [previous] with [next] in one step: false, with nothing
     * changed, when the stored pair is no longer [previous].
     */
    @SessionWriter
    public suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean

    /** Removes every token. */
    @SessionWriter
    public suspend fun clear()
}
