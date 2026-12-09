package com.stridelikeaboss.core.network

import java.io.EOFException
import java.io.IOException
import java.io.InterruptedIOException
import java.net.SocketException
import okhttp3.Interceptor
import okhttp3.Response

/**
 * Repeats a read once after a failure a restart or a deploy of the server
 * causes: a 502, 503 or 504, or a connection that was refused or dropped. A
 * write is never repeated, because the server may have carried it out.
 */
internal class ReadRetryInterceptor(private val pauseMillis: Long, private val sleep: (Long) -> Unit = Thread::sleep) :
    Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        if (request.method != "GET") return chain.proceed(request)

        try {
            val response = chain.proceed(request)
            if (response.code !in RESTART_STATUSES) return response
            response.close()
        } catch (e: IOException) {
            if (!restartFailure(e)) throw e
        }
        pause()
        return chain.proceed(request)
    }

    private fun pause() {
        try {
            sleep(pauseMillis)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            throw InterruptedIOException("Interrupted during the pause before a repeat")
        }
    }

    /**
     * A dropped or refused connection; never a timeout, which Okio raises with
     * the socket's failure as its cause. A sign-in failure has no cause.
     */
    private fun restartFailure(error: IOException): Boolean = error !is InterruptedIOException &&
        generateSequence<Throwable>(error) { it.cause }.any { it is SocketException || it is EOFException }

    internal companion object {
        val RESTART_STATUSES = setOf(502, 503, 504)
    }
}

/**
 * Removes `Retry-After` from each answer before OkHttp reads it: OkHttp sends a
 * request again by itself on a 503 with `Retry-After: 0`, a write included.
 * [ReadRetryInterceptor] decides what is repeated.
 */
internal class RetryAfterStripper : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val response = chain.proceed(chain.request())
        if (response.header(RETRY_AFTER) == null) return response
        return response.newBuilder().removeHeader(RETRY_AFTER).build()
    }

    private companion object {
        const val RETRY_AFTER = "Retry-After"
    }
}
