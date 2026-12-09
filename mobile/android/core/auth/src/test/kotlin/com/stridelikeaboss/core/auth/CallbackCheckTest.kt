package com.stridelikeaboss.core.auth

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class CallbackCheckTest {
    private val https = OAuthRedirect.ClaimedHttps("www.stridelikeaboss.com")
    private val scheme = OAuthRedirect.PrivateScheme

    private fun check(callback: String, redirect: OAuthRedirect = https) =
        CallbackCheck.check(callback, redirect, STATE)

    @Test
    fun `the code is read from a callback to either redirect`() {
        assertEquals(CallbackResult.Code("abc"), check("$HTTPS_CALLBACK?code=abc&state=$STATE"))
        assertEquals(CallbackResult.Code("abc"), check("$SCHEME_CALLBACK?state=$STATE&code=abc", scheme))
        assertEquals("a + stays", CallbackResult.Code("a+b c"), check("$HTTPS_CALLBACK?code=a+b%20c&state=$STATE"))
    }

    @Test
    fun `text outside the basic plane is decoded whole, raw or escaped`() {
        assertEquals(CallbackResult.Code("a\uD83D\uDE00b"), check("$HTTPS_CALLBACK?code=a\uD83D\uDE00b&state=$STATE"))
        assertEquals(CallbackResult.Code("a\uD83D\uDE00b"), check("$HTTPS_CALLBACK?code=a%F0%9F%98%80b&state=$STATE"))
    }

    @Test
    fun `an escape with hex digits that are not ASCII is not decoded`() {
        // Character.digit reads Arabic-Indic and fullwidth four and one as hex, which would decode to A.
        assertNull(PercentEncoding.decode("%\u0664\u0661"))
        assertNull(PercentEncoding.decode("%\uFF14\uFF11"))
        // java.net.URI refuses such an escape too, so the callback fails before it is decoded.
        assertEquals(CallbackResult.Failed, check("$HTTPS_CALLBACK?code=%\u0664\u0661&state=$STATE"))
    }

    @Test
    fun `Android OAuth flow treats error access_denied as a cancel`() {
        assertEquals(CallbackResult.Cancelled, check("$HTTPS_CALLBACK?error=access_denied&state=$STATE"))
        assertEquals(CallbackResult.Cancelled, check("$SCHEME_CALLBACK?error=access_denied&state=$STATE", scheme))
    }

    @Test
    fun `any other error fails even with a code`() {
        assertEquals(CallbackResult.Failed, check("$HTTPS_CALLBACK?error=server_error&code=abc&state=$STATE"))
        assertEquals(CallbackResult.Failed, check("$HTTPS_CALLBACK?error&code=abc&state=$STATE"))
    }

    @Test
    fun `a code never prints`() {
        val result = check("$HTTPS_CALLBACK?code=secret-code&state=$STATE")

        assertEquals("Code(redacted)", result.toString())
        assertFalse(result.toString().contains("secret-code"))
    }

    private companion object {
        const val STATE = "EXAMPLE-state"
        const val HTTPS_CALLBACK = "https://www.stridelikeaboss.com/oauth/callback"
        const val SCHEME_CALLBACK = "com.stridelikeaboss.app:/oauth/callback"
    }
}
