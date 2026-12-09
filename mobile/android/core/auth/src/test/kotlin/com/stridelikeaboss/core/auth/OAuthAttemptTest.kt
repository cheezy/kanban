package com.stridelikeaboss.core.auth

import java.security.SecureRandom
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class OAuthAttemptTest {
    private val production = ServerConfig.parse("https://www.stridelikeaboss.com", debugBuild = false)
    private val localDebug = ServerConfig.parse("http://10.0.2.2:4000", debugBuild = true)
    private val phone = AuthorizeDevice("Pixel 7", DeviceClass.PHONE)

    private fun attempt(server: ServerConfig) = OAuthAttempt(
        verifier = VERIFIER,
        state = "EXAMPLE-state",
        redirect = OAuthRedirect.forServer(server),
        server = server
    )

    @Test
    fun `Android OAuth flow builds the authorize URL with the HTTPS redirect and S256 challenge`() {
        val url = attempt(production).authorizeUrl(phone)

        assertEquals(
            "https://www.stridelikeaboss.com/oauth/authorize?response_type=code&client_id=stride-android" +
                "&redirect_uri=https%3A%2F%2Fwww.stridelikeaboss.com%2Foauth%2Fcallback" +
                "&code_challenge_method=S256&code_challenge=$CHALLENGE&state=EXAMPLE-state" +
                "&device_name=Pixel%207&device_class=phone",
            url
        )
        assertFalse("the verifier never reaches the URL", url.contains(VERIFIER))
    }

    @Test
    fun `the challenge is the S256 of the verifier`() {
        assertEquals(CHALLENGE, attempt(production).challenge)
    }

    @Test
    fun `each attempt makes a new URL-safe verifier and state`() {
        val attempts = List(20) { OAuthAttempt.start(production, SecureRandom()) }
        val values = attempts.flatMap { listOf(it.verifier, it.state) }

        assertEquals("every value is new", values.size, values.toSet().size)
        // ASCII only: isLetterOrDigit would also pass letters base64url never uses.
        val urlSafe = Regex("[A-Za-z0-9_-]{43}")
        values.forEach { value -> assertTrue(value, urlSafe.matches(value)) }
        attempts.forEach { assertNotEquals(it.verifier, it.state) }
    }

    @Test
    fun `the device name is percent-encoded with only unreserved characters left alone`() {
        val url = attempt(production).authorizeUrl(AuthorizeDevice("A+B & C=D é", DeviceClass.TABLET))

        assertTrue(url, url.endsWith("&device_name=A%2BB%20%26%20C%3DD%20%C3%A9&device_class=tablet"))
    }

    @Test
    fun `a debug build on a local server authorizes there with the scheme redirect`() {
        val url = attempt(localDebug).authorizeUrl(phone)

        assertTrue(url, url.startsWith("http://10.0.2.2:4000/oauth/authorize?"))
        assertTrue(url, url.contains("&redirect_uri=com.stridelikeaboss.app%3A%2Foauth%2Fcallback&"))
    }

    @Test
    fun `Android OAuth flow sends the same redirect at authorize and exchange`() {
        assertSameRedirect(
            OAuthAttempt.start(production),
            "https://www.stridelikeaboss.com/oauth/callback",
            "https%3A%2F%2Fwww.stridelikeaboss.com%2Foauth%2Fcallback"
        )
    }

    @Test
    fun `a local debug server gets the same scheme redirect at authorize and exchange`() {
        assertSameRedirect(
            OAuthAttempt.start(localDebug),
            "com.stridelikeaboss.app:/oauth/callback",
            "com.stridelikeaboss.app%3A%2Foauth%2Fcallback"
        )
    }

    private fun assertSameRedirect(attempt: OAuthAttempt, redirect: String, encoded: String) {
        val authorized = attempt.authorizeUrl(phone)
        val exchange = attempt.exchangeParameters("the-code").toMap()

        assertTrue(authorized, authorized.contains("&redirect_uri=$encoded&"))
        assertEquals(redirect, exchange["redirect_uri"])
        assertEquals("stride-android", exchange["client_id"])
        assertEquals("authorization_code", exchange["grant_type"])
        assertEquals(attempt.verifier, exchange["code_verifier"])
        assertEquals("the-code", exchange["code"])
    }

    private companion object {
        // The iOS app's vector (OAuthAttemptTests.swift), checked with openssl.
        const val VERIFIER = "dBjftJeZ4CVP-mA92Q-NtmWN3zLz1wf-kGk2XBxwMLk"
        const val CHALLENGE = "HUoRTFnB9N6pVJ_xr0vr25hif8B2Vm4l6NLwgAqpcgw"
    }
}
