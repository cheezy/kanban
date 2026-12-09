package com.stridelikeaboss.core.network

import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** Which versions and builds the header can carry: only what the server reads. */
@RunWith(Parameterized::class)
class AppVersionTest(private val versionName: String, private val versionCode: Long, private val header: String?) {
    @Test
    fun `the header holds the version only when the server can read it`() {
        assertEquals(header, AppVersion.of(versionName, versionCode)?.toString())
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0} ({1})")
        fun cases(): List<Array<Any?>> = listOf(
            arrayOf("1.0.0", 1L, "android/1.0.0 (1)"),
            arrayOf("0.1.0", 0L, "android/0.1.0 (0)"),
            arrayOf("9999.9999.9999", 999_999_999L, "android/9999.9999.9999 (999999999)"),
            arrayOf("1.0", 1L, null),
            arrayOf("1.0.0.0", 1L, null),
            arrayOf("10000.0.0", 1L, null),
            arrayOf("1.0.0-beta", 1L, null),
            arrayOf("v1.0.0", 1L, null),
            arrayOf("", 1L, null),
            arrayOf("1.0.0", -1L, null),
            arrayOf("1.0.0", 1_000_000_000L, null)
        )
    }
}

class AppVersionInterceptorTest {
    @Test
    fun `the app's version replaces a value the caller set`() {
        val request = send(AppVersion.of("1.2.3", 42))

        assertEquals(listOf("android/1.2.3 (42)"), request.headers.values("X-Stride-App"))
    }

    @Test
    fun `no header is sent when the version could not be read`() {
        assertNull(send(null).headers["X-Stride-App"])
    }

    private fun send(version: AppVersion?) = MockWebServer().use { server ->
        server.start()
        server.enqueue(MockResponse.Builder().code(204).build())
        val client = OkHttpClient.Builder().addInterceptor(AppVersionInterceptor(version)).build()
        client.newCall(
            Request.Builder().url(server.url("/api/me")).header("X-Stride-App", "ios/9.9.9 (9)").build()
        ).execute().close()
        server.takeRequest()
    }
}
