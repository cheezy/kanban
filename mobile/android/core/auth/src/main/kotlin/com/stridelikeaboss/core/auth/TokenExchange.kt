package com.stridelikeaboss.core.auth

/**
 * What the authorization-code grant sends to `/oauth/token`: the code, the
 * attempt's verifier and the one redirect it sent the authorize page, the
 * device and its approval public key. It never prints, since the code and
 * verifier together are a sign-in.
 */
public class AuthorizationGrant(
    public val code: String,
    public val codeVerifier: String,
    public val redirectUri: String,
    public val device: DeviceDetails,
    public val approvalPublicKey: String
) {
    override fun toString(): String = "AuthorizationGrant(redacted)"
}

/** Trades an authorization code for the device's first token pair. core:network's `ApiTokenExchange` is the app's. */
public fun interface TokenExchange {
    /**
     * Sends [grant] once and never again: the server burns a code it refuses.
     * Fails with a [SignInException]: [SignInError.NETWORK] when the server
     * could not be reached, [SignInError.FAILED] for any other answer.
     */
    public suspend fun exchange(grant: AuthorizationGrant): TokenPair
}
