package com.stridelikeaboss.core.network

import java.io.IOException
import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.SocketException
import java.net.SocketTimeoutException
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** What [ReadRetryInterceptor] repeats, with the failures thrown below it and no network. */
class ReadRetryInterceptorTest {
    private val pauses = mutableListOf<Long>()
    private var attempts = 0

    private fun client(sleep: (Long) -> Unit = { pauses += it }, vararg answers: (Interceptor.Chain) -> Response) =
        OkHttpClient.Builder()
            .addInterceptor(ReadRetryInterceptor(PAUSE, sleep))
            .addInterceptor { chain -> answers[attempts++](chain) }
            .build()

    private fun read(client: OkHttpClient): Response = client.newCall(Request.Builder().url(URL).build()).execute()

    @Test
    fun `a refused connection is repeated once after the pause`() {
        val response = read(client(answers = arrayOf({ throw ConnectException("refused") }, ::ok)))

        assertEquals(200, response.code)
        assertEquals(2, attempts)
        assertEquals(listOf(PAUSE), pauses)
    }

    @Test
    fun `the pause sleeps the thread unless another wait is given`() {
        // An interrupt set before the pause ends a real sleep at once, so this waits for nothing.
        val client = OkHttpClient.Builder()
            .addInterceptor(ReadRetryInterceptor(LONG_PAUSE))
            .addInterceptor { chain ->
                if (attempts++ > 0) return@addInterceptor ok(chain)
                Thread.currentThread().interrupt()
                throw ConnectException("refused")
            }
            .build()

        assertThrows(InterruptedIOException::class.java) { read(client) }

        assertTrue("the thread keeps its interrupt", Thread.interrupted())
        assertEquals(1, attempts)
    }

    @Test
    fun `a timeout over a dropped socket is not repeated`() {
        val timeout = SocketTimeoutException("timeout").apply { initCause(SocketException("reset")) }

        val error = assertThrows(SocketTimeoutException::class.java) {
            read(client(answers = arrayOf({ throw timeout }, ::ok)))
        }

        assertEquals("timeout", error.message)
        assertEquals(1, attempts)
    }

    @Test
    fun `an interrupted pause ends the read without a repeat`() {
        val interrupted: (Long) -> Unit = { throw InterruptedException() }

        assertThrows(InterruptedIOException::class.java) {
            read(client(interrupted, { throw ConnectException("refused") }, ::ok))
        }

        assertTrue("the thread keeps its interrupt", Thread.interrupted())
        assertEquals(1, attempts)
    }

    @Test
    fun `a failure with no dropped connection is not repeated`() {
        assertThrows(IOException::class.java) {
            read(client(answers = arrayOf({ throw IOException("unexpected end") }, ::ok)))
        }

        assertEquals(1, attempts)
    }

    private fun ok(chain: Interceptor.Chain): Response = Response.Builder()
        .request(chain.request())
        .protocol(Protocol.HTTP_1_1)
        .code(200)
        .message("OK")
        .body("{}".toResponseBody())
        .build()

    private companion object {
        const val PAUSE = 250L
        const val LONG_PAUSE = 60_000L
        const val URL = "http://stride.test/api/me"
    }
}
