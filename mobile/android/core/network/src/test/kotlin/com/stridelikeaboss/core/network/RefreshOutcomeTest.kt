package com.stridelikeaboss.core.network

import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.SocketEffect
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** What [OAuthTokenRefresher] makes of each answer to a refresh, each sent once. */
@RunWith(Parameterized::class)
internal class RefreshOutcomeTest(
    @Suppress("unused") private val name: String,
    private val answer: MockResponse,
    private val expected: RefreshOutcome
) {
    private val server = MockWebServer()

    @Before
    fun start() = server.start()

    @After
    fun stop() = server.close()

    @Test
    fun `the answer maps to its outcome`() {
        server.enqueue(answer)
        server.enqueue(MockResponse.Builder().code(200).body(TOKENS).build())
        val client = OkHttpClient.Builder().followRedirects(false).retryOnConnectionFailure(false).build()

        val outcome = OAuthTokenRefresher(server.url("/").toString(), client).refresh("refresh-one")

        assertEquals(expected, outcome)
        assertEquals(1, server.requestCount)
    }

    companion object {
        private const val TOKENS =
            """{"access_token":"access-two","token_type":"Bearer","expires_in":3600,"refresh_token":"refresh-two"}"""

        private fun answer(code: Int, body: String = "{}"): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        private fun oauthError(error: String) = """{"error":"$error","error_description":"x"}"""

        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any>> = listOf(
            arrayOf("200 with tokens", answer(200, TOKENS), RefreshOutcome.Refreshed(SECOND)),
            arrayOf("200 unreadable", answer(200, "{\"access_token\":1}"), RefreshOutcome.Unavailable),
            arrayOf("200 not JSON", answer(200, "<html>"), RefreshOutcome.Unavailable),
            arrayOf("200 with no body", answer(200, ""), RefreshOutcome.Unavailable),
            arrayOf("400 invalid_grant", answer(400, oauthError("invalid_grant")), RefreshOutcome.Refused),
            arrayOf("400 invalid_grant alone", answer(400, """{"error":"invalid_grant"}"""), RefreshOutcome.Refused),
            arrayOf("400 invalid_request", answer(400, oauthError("invalid_request")), RefreshOutcome.Unavailable),
            arrayOf("400 invalid_client", answer(400, oauthError("invalid_client")), RefreshOutcome.Unavailable),
            arrayOf("400 not JSON", answer(400, "invalid_grant"), RefreshOutcome.Unavailable),
            arrayOf(
                "400 error not a string",
                answer(400, """{"error":["invalid_grant"]}"""),
                RefreshOutcome.Unavailable
            ),
            arrayOf("401 invalid_grant", answer(401, oauthError("invalid_grant")), RefreshOutcome.Unavailable),
            arrayOf("406", answer(406), RefreshOutcome.Unavailable),
            arrayOf("426", answer(426), RefreshOutcome.Unavailable),
            arrayOf("429", answer(429), RefreshOutcome.Unavailable),
            arrayOf("500", answer(500), RefreshOutcome.Unavailable),
            arrayOf("503", answer(503), RefreshOutcome.Unavailable),
            arrayOf("302", answer(302), RefreshOutcome.Unavailable),
            arrayOf(
                "connection lost",
                MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build(),
                RefreshOutcome.Unavailable
            )
        )
    }
}
