package com.stridelikeaboss.core.network.live

import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import com.stridelikeaboss.core.network.FakeSessionTokens
import com.stridelikeaboss.core.network.ReadRetryInterceptor
import com.stridelikeaboss.core.network.RecordingCleanup
import com.stridelikeaboss.core.network.SECOND
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.UpdateRequired
import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import java.util.concurrent.Executors
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test

/**
 * Through the real client, `POST /api/me/socket_token`'s token is the token; a
 * refusal for the plan or the app's version is unavailable, and a 426 asks for
 * the update; a refused refresh signs out; and every other answer the contract
 * names, a 201 with no body included, is a failure to try again, with a 429
 * sent only once.
 */
class SocketTokenAnswerApiTest {
    private val server = MockWebServer()
    private val tokens = FakeSessionTokens()
    private val update = AppUpdateState { url -> "link:$url" }
    private lateinit var io: ExecutorCoroutineDispatcher

    @Before
    fun start() {
        server.start()
        io = Executors.newFixedThreadPool(2).asCoroutineDispatcher()
    }

    @After
    fun stop() {
        io.close()
        server.close()
    }

    private fun api(): StrideApi = ApiClient.create(
        baseUrl = server.url("/").toString(),
        version = AppVersion.of("1.2.3", 42),
        tokens = tokens,
        update = update,
        cleanups = setOf(RecordingCleanup()),
        io = io,
        readRetry = ReadRetryInterceptor(0L) {}
    )

    @Test
    fun `a 201 with a token is the token`() = runTest {
        server.enqueue(answer(201, SharedFixtures.body("createMySocketToken")))

        val token = SocketTokenAnswer.from(api())

        assertEquals("EXAMPLE-socket-token-for-previews-only", (token as SocketTokenAnswer.Token).value)
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/me/socket_token", request.url.encodedPath)
    }

    @Test
    fun `a 201 with no body is a failure to try again`() = runTest {
        server.enqueue(answer(201, ""))

        assertEquals(SocketTokenAnswer.Failed, SocketTokenAnswer.from(api()))
    }

    @Test
    fun `a 403 for a plan without the app is unavailable`() = runTest {
        server.enqueue(answer(403, PLAN_REQUIRED))

        assertEquals(SocketTokenAnswer.Unavailable, SocketTokenAnswer.from(api()))
    }

    @Test
    fun `a 426 is unavailable and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(SocketTokenAnswer.Unavailable, SocketTokenAnswer.from(api()))
        assertEquals(UpdateRequired("link:$STORE_URL"), update.required.value)
    }

    @Test
    fun `a 401 whose refresh is refused signs out`() = runTest {
        server.enqueue(answer(401, "{}"))
        server.enqueue(answer(400, INVALID_GRANT))

        assertEquals(SocketTokenAnswer.SignedOut, SocketTokenAnswer.from(api()))
        assertNull(tokens.pair)
    }

    @Test
    fun `a 401 after a good refresh is a failure to try again`() = runTest {
        server.enqueue(answer(401, "{}"))
        server.enqueue(answer(200, NEW_TOKENS))
        server.enqueue(answer(401, "{}"))

        assertEquals(SocketTokenAnswer.Failed, SocketTokenAnswer.from(api()))
        assertEquals(SECOND, tokens.pair)
    }

    @Test
    fun `a 400 is a failure to try again`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(SocketTokenAnswer.Failed, SocketTokenAnswer.from(api()))
    }

    @Test
    fun `a 406 is a failure to try again`() = runTest {
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))

        assertEquals(SocketTokenAnswer.Failed, SocketTokenAnswer.from(api()))
    }

    @Test
    fun `a 429 is a failure to try again and is not sent twice`() = runTest {
        server.enqueue(answer(429, TOO_MANY))
        server.enqueue(answer(201, SharedFixtures.body("createMySocketToken")))

        assertEquals(SocketTokenAnswer.Failed, SocketTokenAnswer.from(api()))
        assertEquals(1, server.requestCount)
    }

    private companion object {
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val PLAN_REQUIRED =
            """{"error":"plan_required","feature":"mobile_app","message":"The Stride app is available to boards in an Organization."}"""
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""
        const val INVALID_GRANT = """{"error":"invalid_grant","error_description":"The refresh token was used."}"""
        const val TOO_MANY = """{"error":"Too many requests"}"""
        const val NEW_TOKENS =
            """{"access_token":"access-two","token_type":"Bearer","expires_in":3600,"refresh_token":"refresh-two"}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()
    }
}
