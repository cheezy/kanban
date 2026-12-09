package com.stridelikeaboss.core.network

import kotlinx.coroutines.test.UnconfinedTestDispatcher
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody

/**
 * The app's [OkHttpStrideApi] over a client whose every call an OkHttp
 * interceptor answers with [body] and no network. It runs each fixture through
 * the generated methods' own return types and decoding, which
 * `FixtureStrideApi` skips.
 */
internal class GeneratedClientStrideApi(body: String) :
    StrideApi by OkHttpStrideApi(BASE, answering(body), UnconfinedTestDispatcher())

private const val BASE = "http://stride.test"

private fun answering(body: String): OkHttpClient = OkHttpClient.Builder()
    .addInterceptor { chain ->
        Response.Builder()
            .request(chain.request())
            .protocol(Protocol.HTTP_1_1)
            .code(200)
            .message("OK")
            .body(body.toResponseBody("application/json".toMediaType()))
            .build()
    }
    .build()
