package com.stridelikeaboss.core.auth

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/**
 * Each callback the check must refuse, one case per row so one failing row
 * does not hide the rest. The rule is the task's testing_strategy line. The
 * constructor is internal because [OAuthRedirect] is; it is still public on
 * the JVM, which JUnit's Parameterized runner needs.
 */
@RunWith(Parameterized::class)
class CallbackCheckRefusalTest internal constructor(
    private val rule: String,
    private val callback: String,
    private val redirect: OAuthRedirect
) {
    @Test
    fun `the callback fails and is not owned`() {
        assertEquals(rule, CallbackResult.Failed, CallbackCheck.check(callback, redirect, STATE))
        assertFalse(rule, CallbackCheck.owns(callback, redirect, STATE))
    }

    companion object {
        private const val STATE = "EXAMPLE-state"
        private const val HTTPS_CALLBACK = "https://www.stridelikeaboss.com/oauth/callback"
        private const val SCHEME_CALLBACK = "com.stridelikeaboss.app:/oauth/callback"
        private const val WRONG_PLACE = "Android OAuth flow rejects a callback with the wrong host or path"
        private const val LOOK_ALIKE =
            "Android OAuth flow rejects a callback with a port, a user, a trailing slash or a look-alike host"
        private const val WRONG_STATE = "Android OAuth flow rejects a callback with the wrong state"
        private val https = OAuthRedirect.ClaimedHttps("www.stridelikeaboss.com")
        private val scheme = OAuthRedirect.PrivateScheme

        private fun place(rule: String, place: String, redirect: OAuthRedirect = https) =
            arrayOf(rule, "$place?code=abc&state=$STATE", redirect)

        private fun query(rule: String, query: String) = arrayOf(rule, "$HTTPS_CALLBACK?$query", https)

        @JvmStatic
        @Parameterized.Parameters(name = "{0}: {1}")
        fun cases(): List<Array<Any>> = listOf(
            place(WRONG_PLACE, "https://stridelikeaboss.com/oauth/callback"),
            place(WRONG_PLACE, "https://evil.example/oauth/callback"),
            place(WRONG_PLACE, "https://www.stridelikeaboss.com/oauth/other"),
            place(WRONG_PLACE, "https://www.stridelikeaboss.com/callback"),
            place(WRONG_PLACE, "http://www.stridelikeaboss.com/oauth/callback"),
            place(WRONG_PLACE, SCHEME_CALLBACK),
            place(WRONG_PLACE, "com.stridelikeaboss.other:/oauth/callback", scheme),
            place(WRONG_PLACE, "com.stridelikeaboss.app://oauth/callback", scheme),
            place(WRONG_PLACE, "com.stridelikeaboss.app:///oauth/callback", scheme),
            place(WRONG_PLACE, "com.stridelikeaboss.app://@/oauth/callback", scheme),
            place(WRONG_PLACE, "com.stridelikeaboss.app:/oauth/other", scheme),
            place(WRONG_PLACE, HTTPS_CALLBACK, scheme),
            place(LOOK_ALIKE, "https://www.stridelikeaboss.com:8443/oauth/callback"),
            place(LOOK_ALIKE, "https://www.stridelikeaboss.com:443/oauth/callback"),
            place(LOOK_ALIKE, "https://pat@www.stridelikeaboss.com/oauth/callback"),
            place(LOOK_ALIKE, "https://pat:secret@www.stridelikeaboss.com/oauth/callback"),
            place(LOOK_ALIKE, "https://:secret@www.stridelikeaboss.com/oauth/callback"),
            place(LOOK_ALIKE, "https://@www.stridelikeaboss.com/oauth/callback"),
            place(LOOK_ALIKE, "https://www.stridelikeaboss.com/oauth/callback/"),
            place(LOOK_ALIKE, "https://www.stridelikeaboss.com.evil.example/oauth/callback"),
            place(LOOK_ALIKE, "https://WWW.STRIDELIKEABOSS.COM/oauth/callback"),
            place(LOOK_ALIKE, "$SCHEME_CALLBACK/", scheme),
            place(LOOK_ALIKE, "not a url "),
            query(WRONG_STATE, "code=abc&state=another"),
            query(WRONG_STATE, "code=abc"),
            query(WRONG_STATE, "code=abc&state="),
            query(WRONG_STATE, "code=abc&state"),
            query(WRONG_STATE, "code=abc&state=$STATE&state=$STATE"),
            query(WRONG_STATE, "code=abc&state=EXAMPLE-STATE"),
            query(WRONG_STATE, "error=access_denied&state=another"),
            query(WRONG_STATE, "error=access_denied"),
            query(WRONG_STATE, "code=abc&state=%ZZ")
        )
    }
}
