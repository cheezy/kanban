package com.stridelikeaboss.core.network

import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** The `store_url` each 426 answer hands to the app's link check, or null. */
@RunWith(Parameterized::class)
class UpdateRequiredInterceptorTest(
    @Suppress("unused") private val name: String,
    private val body: String,
    private val storeUrl: String?
) {
    @Test
    fun `a 426 sets the update state with the answer's store_url`() {
        val update = AppUpdateState { url -> "link:$url" }

        val delivered = send(update, 426, body)

        assertEquals(UpdateRequired("link:$storeUrl"), update.required.value)
        assertEquals(body, delivered)
    }

    companion object {
        private const val PLAY = "https://play.google.com/store/apps/details?id=x"
        private const val JSON = """{"store_url":"$PLAY"}"""
        private val FULL = JSON + " ".repeat(UpdateRequiredInterceptor.MAX_BODY.toInt() - JSON.length)
        private val LONG = "$FULL "

        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun cases(): List<Array<Any?>> = listOf(
            arrayOf("store_url", """{"error":"app_update_required","store_url":"$PLAY"}""", PLAY),
            arrayOf("no store_url", """{"error":"app_update_required"}""", null),
            arrayOf("store_url not a string", """{"store_url":42}""", null),
            arrayOf("store_url null", """{"store_url":null}""", null),
            arrayOf("an array", """["$PLAY"]""", null),
            arrayOf("not JSON", "<html>Upgrade</html>", null),
            arrayOf("empty", "", null),
            arrayOf("16 KiB", FULL, PLAY),
            arrayOf("longer than 16 KiB", LONG, null)
        )

        internal fun send(update: AppUpdateState, code: Int, body: String): String = MockWebServer().use { server ->
            server.start()
            server.enqueue(MockResponse.Builder().code(code).body(body).build())
            val client = OkHttpClient.Builder().addInterceptor(UpdateRequiredInterceptor(update)).build()
            client.newCall(Request.Builder().url(server.url("/api/me")).build()).execute().use { it.body.string() }
        }
    }
}
