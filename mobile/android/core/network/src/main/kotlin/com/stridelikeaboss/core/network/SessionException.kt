package com.stridelikeaboss.core.network

import java.io.IOException

/**
 * Why a request was not sent, or not sent again, with a token. Each is an
 * [IOException] so OkHttp passes it to the caller as it is; none holds a
 * token, a request or an answer.
 */
public sealed class SessionException(message: String) : IOException(message) {
    /** No sign-in: none stored, or the server refused to refresh it. */
    public class SignedOut : SessionException("Signed out")

    /**
     * The token was refused and no new one could be had just now: offline,
     * the server busy, or an answer the app could not read. The sign-in stays.
     */
    public class RefreshUnavailable : SessionException("The token could not be refreshed")

    /** The token store could not be read or written just now. */
    public class TokenStoreUnavailable : SessionException("The token store is unavailable")
}

/**
 * Something that holds data of the signed-in person, such as the cache or the
 * push token, and forgets it when the server refuses the sign-in.
 */
public fun interface SessionCleanup {
    public suspend fun clearForSignOut()
}
