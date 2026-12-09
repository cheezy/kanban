package com.stridelikeaboss.core.auth

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class OAuthRedirectTest {
    private fun redirectFor(url: String, debugBuild: Boolean) =
        OAuthRedirect.forServer(ServerConfig.parse(url, debugBuild))

    // The name is the task's testing_strategy line, word for word; the local
    // servers are OAuthRedirectLocalServerTest's cases.
    @Suppress("ktlint:standard:max-line-length")
    @Test
    fun `Android OAuth flow picks the scheme redirect only in a debug build pointed at a local http server, and the HTTPS redirect otherwise`() {
        assertEquals(
            OAuthRedirect.ClaimedHttps("www.stridelikeaboss.com"),
            redirectFor("https://www.stridelikeaboss.com", debugBuild = true)
        )
        assertEquals(
            OAuthRedirect.ClaimedHttps("www.stridelikeaboss.com"),
            redirectFor("https://www.stridelikeaboss.com", debugBuild = false)
        )
        assertEquals(
            OAuthRedirect.ClaimedHttps("review.example"),
            redirectFor("https://review.example", debugBuild = true)
        )
    }

    @Test
    fun `the redirects are the values the API contract lists`() {
        assertEquals(
            "https://www.stridelikeaboss.com/oauth/callback",
            redirectFor("https://www.stridelikeaboss.com", debugBuild = false).uri
        )
        assertEquals("com.stridelikeaboss.app:/oauth/callback", OAuthRedirect.PrivateScheme.uri)
        assertEquals("stride-android", OAuthAttempt.CLIENT_ID)
    }

    @Test
    fun `a server URL is https with no port, or http to a local host in a debug build`() {
        val production = ServerConfig.parse("https://www.stridelikeaboss.com/", debugBuild = false)
        assertEquals("https://www.stridelikeaboss.com", production.origin)
        assertEquals("http://10.0.2.2:4000", ServerConfig.parse("http://10.0.2.2:4000", debugBuild = true).origin)
        assertTrue(ServerConfig.parse("http://localhost", debugBuild = true).isLocalHttp)
    }
}
