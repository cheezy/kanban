package com.stridelikeaboss.core.auth

import java.security.SecureRandom

/**
 * The steps of one web sign-in, in the iOS app's order (`OAuthSignIn.swift`):
 * make the approval key, open the authorize page, wait for its callback,
 * trade the code once and keep the pair.
 *
 * The key comes first: the code lives 60 seconds, and a device that cannot
 * hold a key should not go through the web. One attempt keeps one redirect,
 * sent at the authorize page and again at the exchange, since the server
 * binds the code to it.
 */
public class OAuthFlow(
    private val server: ServerConfig,
    private val callbacks: SignInCallbacks,
    private val keys: ApprovalKeyMaker,
    private val exchange: TokenExchange,
    private val store: SignInStore,
    private val random: SecureRandom = SecureRandom()
) {
    /**
     * Signs the device in. [openAuthorizePage] is given the authorize URL
     * once the callback is waited on, and shows it in a browser; it is not
     * called when the key cannot be made.
     */
    public suspend fun signIn(device: DeviceDetails, openAuthorizePage: (String) -> Unit): SignInResult = try {
        val key = keys.makeKey()
        val attempt = OAuthAttempt.start(server, random)
        val code = authorize(attempt, device, openAuthorizePage)
        val grant = AuthorizationGrant(code, attempt.verifier, attempt.redirect.uri, device, key.publicKey)
        save(exchange.exchange(grant))
        SignInResult.SignedIn
    } catch (e: SignInException) {
        SignInResult.Failed(e.error)
    }

    /** The browser closed with no callback: the waiting sign-in ends as cancelled. */
    public fun browserClosed() {
        callbacks.end(CallbackResult.Cancelled)
    }

    /** Nothing could open the authorize page: the waiting sign-in fails. */
    public fun browserUnavailable() {
        callbacks.end(CallbackResult.Failed)
    }

    private suspend fun authorize(attempt: OAuthAttempt, device: DeviceDetails, open: (String) -> Unit): String {
        val result =
            try {
                callbacks.await(attempt) { open(attempt.authorizeUrl(device.authorize)) }
            } finally {
                // A cancelled caller's attempt must not take a callback that comes later.
                callbacks.cancel(attempt)
            }
        return when (result) {
            is CallbackResult.Code -> result.value
            CallbackResult.Cancelled -> throw SignInException(SignInError.CANCELLED)
            CallbackResult.Failed -> throw SignInException(SignInError.FAILED)
        }
    }

    private suspend fun save(pair: TokenPair) {
        try {
            store.save(pair)
        } catch (_: TokenStoreException) {
            throw SignInException(SignInError.FAILED)
        }
    }
}
