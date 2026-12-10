package com.stridelikeaboss.core.auth

import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

/**
 * One press of Sign in: a fresh PKCE verifier and `state`, and the one
 * redirect the attempt uses at the authorize page and at the token exchange.
 * The verifier and state live in memory only and never reach the authorize URL
 * (the verifier) or a log. Ports the iOS app's `OAuthAttempt`.
 */
public class OAuthAttempt internal constructor(
    internal val verifier: String,
    internal val state: String,
    internal val redirect: OAuthRedirect,
    private val server: ServerConfig
) {
    /** The S256 challenge: the unpadded base64url SHA-256 of the verifier. */
    internal val challenge: String =
        base64Url(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray(Charsets.US_ASCII)))

    /**
     * The authorize page's URL on the configured server, its query in the
     * order the iOS app sends it, every value percent-encoded.
     */
    public fun authorizeUrl(device: AuthorizeDevice): String {
        val query =
            listOf(
                "response_type" to "code",
                "client_id" to CLIENT_ID,
                "redirect_uri" to redirect.uri,
                "code_challenge_method" to "S256",
                "code_challenge" to challenge,
                "state" to state,
                "device_name" to device.name,
                "device_class" to device.deviceClass.value
            ).joinToString("&") { (name, value) -> "$name=${PercentEncoding.encode(value)}" }
        return "${server.origin}/oauth/authorize?$query"
    }

    /**
     * The fields of the authorization-code grant this attempt fixes. The token
     * exchange adds the device fields; its `redirect_uri` is always the one the
     * authorize page got.
     */
    internal fun exchangeParameters(code: String): List<Pair<String, String>> = listOf(
        "grant_type" to "authorization_code",
        "client_id" to CLIENT_ID,
        "code" to code,
        "code_verifier" to verifier,
        "redirect_uri" to redirect.uri
    )

    /** Reads the code from a callback, or says why there is none; see [CallbackCheck]. */
    internal fun check(callback: String): CallbackResult = CallbackCheck.check(callback, redirect, state)

    /** Whether the callback is to this attempt's redirect with its state; see [CallbackCheck.owns]. */
    internal fun owns(callback: String): Boolean = CallbackCheck.owns(callback, redirect, state)

    public companion object {
        internal const val CLIENT_ID = "stride-android"
        private const val RANDOM_BYTES = 32

        /** Starts an attempt with a new verifier and state, and the redirect [OAuthRedirect.forServer] picks. */
        public fun start(server: ServerConfig, random: SecureRandom = SecureRandom()): OAuthAttempt = OAuthAttempt(
            verifier = randomValue(random),
            state = randomValue(random),
            redirect = OAuthRedirect.forServer(server),
            server = server
        )

        private fun randomValue(random: SecureRandom): String =
            base64Url(ByteArray(RANDOM_BYTES).also(random::nextBytes))

        private fun base64Url(bytes: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    }
}

/** The device fields the authorize page shows and the server records with the code. */
public data class AuthorizeDevice(val name: String, val deviceClass: DeviceClass)

public enum class DeviceClass(internal val value: String) {
    PHONE("phone"),
    TABLET("tablet")
}

/** What a callback means for the attempt waiting on it. */
public sealed interface CallbackResult {
    /** The code, which never prints. */
    public class Code(public val value: String) : CallbackResult {
        override fun toString(): String = "Code(redacted)"

        override fun equals(other: Any?): Boolean = other is Code && other.value == value

        override fun hashCode(): Int = value.hashCode()
    }

    /** The person pressed Cancel on the authorize page. */
    public data object Cancelled : CallbackResult

    /** Anything else: a wrong place, a wrong state, a server error or no code. */
    public data object Failed : CallbackResult
}
