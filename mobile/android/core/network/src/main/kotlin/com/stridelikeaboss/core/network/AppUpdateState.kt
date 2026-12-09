package com.stridelikeaboss.core.network

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Interceptor
import okhttp3.Response

/**
 * Whether the server still accepts this version of the app. Once it answers
 * 426, the app stays refused until it is updated and started again, so the
 * first answer's link is kept.
 *
 * [storeLink] turns the server's `store_url`, or null when the answer named
 * none, into the page to open: the app checks it is a Google Play page.
 */
public class AppUpdateState(private val storeLink: (String?) -> String) {
    private val state = MutableStateFlow<UpdateRequired?>(null)

    /** Null while this version is accepted. */
    public val required: StateFlow<UpdateRequired?> = state.asStateFlow()

    internal fun requireUpdate(storeUrl: String?) {
        if (state.value == null) state.compareAndSet(null, UpdateRequired(storeLink(storeUrl)))
    }
}

/** The server refused this version; [storeLink] is where to get the update. */
public data class UpdateRequired(val storeLink: String)

/**
 * Tells [update] when the server answers 426, which it does whether or not
 * the token is good, the refresh request's included. The answer still goes on
 * to the caller, body and all.
 */
internal class UpdateRequiredInterceptor(private val update: AppUpdateState) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val response = chain.proceed(chain.request())
        if (response.code == UPGRADE_REQUIRED) update.requireUpdate(storeUrl(response))
        return response
    }

    /** Null when the body is missing, too long to be the server's or unreadable. */
    private fun storeUrl(response: Response): String? {
        val bytes = response.peekBody(MAX_BODY + 1).bytes()
        if (bytes.size > MAX_BODY) return null
        return try {
            (Json.parseToJsonElement(bytes.decodeToString()) as? JsonObject)
                ?.get("store_url")
                ?.let { it as? JsonPrimitive }
                ?.takeIf { it.isString }
                ?.content
        } catch (e: SerializationException) {
            null
        }
    }

    internal companion object {
        const val UPGRADE_REQUIRED = 426
        const val MAX_BODY = 16L * 1024
    }
}
