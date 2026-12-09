package com.stridelikeaboss.core.auth

import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** Callbacks the attempt owns that still carry no single, non-empty code. */
@RunWith(Parameterized::class)
class CallbackCheckNoCodeTest(private val query: String) {
    @Test
    fun `Android OAuth flow rejects a callback with no code`() {
        assertEquals(
            CallbackResult.Failed,
            CallbackCheck.check("$HTTPS_CALLBACK?$query", OAuthRedirect.ClaimedHttps("www.stridelikeaboss.com"), STATE)
        )
    }

    companion object {
        private const val STATE = "EXAMPLE-state"
        private const val HTTPS_CALLBACK = "https://www.stridelikeaboss.com/oauth/callback"

        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<String> = listOf(
            "state=$STATE",
            "code=&state=$STATE",
            "code&state=$STATE",
            "code=a&code=b&state=$STATE"
        )
    }
}
