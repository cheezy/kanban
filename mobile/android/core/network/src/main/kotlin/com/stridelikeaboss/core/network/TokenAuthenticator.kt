package com.stridelikeaboss.core.network

import kotlinx.coroutines.runBlocking // lesson-ok: OkHttp's interceptor and Authenticator are blocking calls on OkHttp's own threads
import okhttp3.Authenticator
import okhttp3.Interceptor
import okhttp3.Request
import okhttp3.Response
import okhttp3.Route

/**
 * Sends the current access token with every request but the OAuth ones,
 * which carry their own credentials in the body.
 */
internal class BearerInterceptor(private val coordinator: RefreshCoordinator) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        if (request.url.encodedPath.startsWith(OAUTH_PATH)) return chain.proceed(request)

        // lesson-ok: OkHttp calls interceptors on its own blocking thread (the API client's IO dispatcher), never the main thread
        val pair = runBlocking { coordinator.current() }
        return chain.proceed(request.withToken(pair.accessToken))
    }

    private companion object {
        const val OAUTH_PATH = "/oauth/"
    }
}

/**
 * Answers a 401 by refreshing the refused token once and repeating the
 * request with the new one. It gives up on a request that was already
 * repeated, and on one that sent no token, so a refresh never loops.
 */
internal class TokenAuthenticator(private val coordinator: RefreshCoordinator) : Authenticator {
    override fun authenticate(route: Route?, response: Response): Request? {
        if (response.priorResponse != null) return null
        val refused = response.request.header(StrideHeaders.AUTHORIZATION)
            ?.removePrefix(BEARER)
            ?: return null

        // lesson-ok: OkHttp calls the authenticator on its own blocking thread (the API client's IO dispatcher), never the main thread
        val pair = runBlocking { coordinator.replacing(refused) }
        return response.request.withToken(pair.accessToken)
    }
}

private const val BEARER = "Bearer "

private fun Request.withToken(accessToken: String): Request =
    newBuilder().header(StrideHeaders.AUTHORIZATION, BEARER + accessToken).build()
