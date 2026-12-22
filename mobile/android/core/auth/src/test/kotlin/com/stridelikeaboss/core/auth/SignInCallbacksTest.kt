package com.stridelikeaboss.core.auth

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SignInCallbacksTest {
    private val production = ServerConfig.parse("https://www.stridelikeaboss.com", debugBuild = false)
    private val callbacks = SignInCallbacks(production)
    private val results = mutableListOf<CallbackResult>()

    private fun attempt() = OAuthAttempt(
        verifier = "v".repeat(43),
        state = STATE,
        redirect = OAuthRedirect.forServer(production),
        server = production
    )

    @Test
    fun `a callback with no sign-in waiting opens on the web with web=1`() {
        assertEquals(
            CallbackRoute.OpenOnWeb("$CALLBACK?code=abc&state=xyz&web=1"),
            callbacks.receive("$CALLBACK?code=abc&state=xyz")
        )
        assertEquals(CallbackRoute.OpenOnWeb("$CALLBACK?web=1"), callbacks.receive(CALLBACK))
        assertEquals(CallbackRoute.OpenOnWeb("$CALLBACK?a=b&web=1#top"), callbacks.receive("$CALLBACK?a=b#top"))
    }

    @Test
    fun `an already marked page keeps a single web=1`() {
        assertEquals(CallbackRoute.OpenOnWeb("$CALLBACK?web=1&code=abc"), callbacks.receive("$CALLBACK?web=1&code=abc"))
    }

    @Test
    fun `a local server has no web page to mark`() {
        val local = SignInCallbacks(ServerConfig.parse("http://10.0.2.2:4000", debugBuild = true))
        assertEquals(CallbackRoute.OpenApp, local.receive(CALLBACK))
        assertEquals(CallbackRoute.OpenApp, local.receive("https://10.0.2.2/oauth/callback?code=abc"))
    }

    @Test
    fun `a waiting sign-in gets the callback once`() {
        callbacks.begin(attempt()) { results += it }

        assertEquals(CallbackRoute.Answered, callbacks.receive("$CALLBACK?code=abc&state=$STATE"))
        assertEquals(listOf<CallbackResult>(CallbackResult.Code("abc")), results)
        assertEquals(
            CallbackRoute.OpenOnWeb("$CALLBACK?code=abc&state=$STATE&web=1"),
            callbacks.receive("$CALLBACK?code=abc&state=$STATE")
        )
        assertEquals(1, results.size)
    }

    @Test
    fun `a callback the waiting sign-in does not own leaves it waiting`() {
        callbacks.begin(attempt()) { results += it }

        assertEquals(
            CallbackRoute.OpenOnWeb("$CALLBACK?error=access_denied&state=forged&web=1"),
            callbacks.receive("$CALLBACK?error=access_denied&state=forged")
        )
        assertEquals(
            CallbackRoute.OpenApp,
            callbacks.receive("https://evil.example/oauth/callback?code=x&state=$STATE")
        )
        assertEquals(
            CallbackRoute.OpenOnWeb("$CALLBACK/?code=x&state=$STATE&web=1"),
            callbacks.receive("$CALLBACK/?code=x&state=$STATE")
        )
        assertEquals(emptyList<CallbackResult>(), results)

        assertEquals(CallbackRoute.Answered, callbacks.receive("$CALLBACK?code=abc&state=$STATE"))
        assertEquals(listOf<CallbackResult>(CallbackResult.Code("abc")), results)
    }

    @Test
    fun `a new attempt replaces the waiting one, which is told it was cancelled`() {
        val first = mutableListOf<CallbackResult>()
        callbacks.begin(attempt()) { first += it }
        callbacks.begin(attempt()) { results += it }

        assertEquals(listOf<CallbackResult>(CallbackResult.Cancelled), first)
        assertEquals(CallbackRoute.Answered, callbacks.receive("$CALLBACK?code=abc&state=$STATE"))
        assertEquals(listOf<CallbackResult>(CallbackResult.Code("abc")), results)
        assertEquals(1, first.size)
    }

    @Test
    fun `a cancelled attempt waits no more`() {
        val attempt = attempt()
        callbacks.begin(attempt) { results += it }
        callbacks.cancel(attempt)

        assertEquals(
            CallbackRoute.OpenOnWeb("$CALLBACK?code=abc&state=$STATE&web=1"),
            callbacks.receive("$CALLBACK?code=abc&state=$STATE")
        )
        assertEquals(emptyList<CallbackResult>(), results)
    }

    @Test
    fun `a late cancel from an earlier press leaves the new attempt waiting`() {
        val earlier = attempt()
        callbacks.begin(earlier) { }
        callbacks.begin(attempt()) { results += it }
        callbacks.cancel(earlier)

        assertEquals(CallbackRoute.Answered, callbacks.receive("$CALLBACK?code=abc&state=$STATE"))
        assertEquals(listOf<CallbackResult>(CallbackResult.Code("abc")), results)
    }

    @Test
    fun `a waiting sign-in is told the person cancelled`() {
        callbacks.begin(attempt()) { results += it }

        assertEquals(CallbackRoute.Answered, callbacks.receive("$CALLBACK?error=access_denied&state=$STATE"))
        assertEquals(listOf<CallbackResult>(CallbackResult.Cancelled), results)
    }

    @Test
    fun `an awaited attempt already waits when its page opens`() = runTest {
        var route: CallbackRoute? = null

        val result = callbacks.await(attempt()) { route = callbacks.receive("$CALLBACK?code=abc&state=$STATE") }

        assertEquals(CallbackRoute.Answered, route)
        assertEquals(CallbackResult.Code("abc"), result)
    }

    @Test
    fun `an awaited attempt a new one replaces resumes as cancelled`() = runTest {
        val result = callbacks.await(attempt()) { callbacks.begin(attempt()) { results += it } }

        assertEquals(CallbackResult.Cancelled, result)
        assertEquals(emptyList<CallbackResult>(), results)
    }

    @Test
    fun `an end with no callback gives the waiting attempt its result once`() {
        callbacks.begin(attempt()) { results += it }

        callbacks.end(CallbackResult.Failed)
        callbacks.end(CallbackResult.Cancelled)

        assertEquals(listOf<CallbackResult>(CallbackResult.Failed), results)
        assertEquals(
            CallbackRoute.OpenOnWeb("$CALLBACK?code=abc&state=$STATE&web=1"),
            callbacks.receive("$CALLBACK?code=abc&state=$STATE")
        )
    }

    @Test
    fun `an end after the callback changes nothing`() {
        callbacks.begin(attempt()) { results += it }
        callbacks.receive("$CALLBACK?code=abc&state=$STATE")

        callbacks.end(CallbackResult.Cancelled)

        assertEquals(listOf<CallbackResult>(CallbackResult.Code("abc")), results)
    }

    @Test
    fun `a URL that does not parse is not a Stride page`() {
        assertNull(OnWeb.mark("https://www.stridelikeaboss.com/a b", production))
    }

    @Test
    fun `a Stride page is marked once, after its query and before its fragment`() {
        val page = "https://www.stridelikeaboss.com/boards/12/tasks/9/edit"
        val marked = mapOf(
            page to "$page?web=1",
            "$page?tab=files#comment-4" to "$page?tab=files&web=1#comment-4",
            "$page?web=1#comment-4" to "$page?web=1#comment-4"
        )

        assertEquals(marked, marked.keys.associateWith { url -> OnWeb.mark(url, production) })
    }

    @Test
    fun `a page of another site is not marked`() {
        val others = listOf(
            "https://stridelikeaboss.com/review",
            "https://www.stridelikeaboss.com.evil.example/review",
            "https://www.stridelikeaboss.com@evil.example/review",
            "https://www.stridelikeaboss.com:444/review",
            "http://www.stridelikeaboss.com/review",
            "/review"
        )

        assertEquals(emptyList<String>(), others.mapNotNull { url -> OnWeb.mark(url, production) })
    }

    private companion object {
        const val STATE = "EXAMPLE-state"
        const val CALLBACK = "https://www.stridelikeaboss.com/oauth/callback"
    }
}
