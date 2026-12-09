package com.stridelikeaboss.core.auth

/**
 * The device's access and refresh tokens, which change together. Its
 * `toString` never prints them, so a pair that reaches a log, a crash report
 * or an assertion message shows no token.
 */
internal data class TokenPair(val accessToken: String, val refreshToken: String) {
    override fun toString(): String = "TokenPair(redacted)"
}
