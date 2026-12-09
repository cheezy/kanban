package com.stridelikeaboss.core.network

import okhttp3.Interceptor
import okhttp3.Response

/**
 * The version and build of the app in the form the server reads,
 * `android/1.0.0 (42)`: the server tells from it whether this version may
 * still be used, and ignores a value it cannot read.
 */
public class AppVersion private constructor(internal val headerValue: String) {
    override fun equals(other: Any?): Boolean = other is AppVersion && other.headerValue == headerValue

    override fun hashCode(): Int = headerValue.hashCode()

    override fun toString(): String = headerValue

    public companion object {
        private val VERSION = Regex("[0-9]{1,4}(\\.[0-9]{1,4}){2}")
        private const val MAX_BUILD = 999_999_999L

        /** Null when the server could not read the version or the build. */
        public fun of(versionName: String, versionCode: Long): AppVersion? =
            if (VERSION.matches(versionName) && versionCode in 0..MAX_BUILD) {
                AppVersion("android/$versionName ($versionCode)")
            } else {
                null
            }
    }
}

internal object StrideHeaders {
    const val APP = "X-Stride-App"
    const val AUTHORIZATION = "Authorization"
}

/**
 * Puts the app's version on every request, in place of any value the caller
 * set, and sends none when the version could not be read.
 */
internal class AppVersionInterceptor(private val version: AppVersion?) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request().newBuilder().removeHeader(StrideHeaders.APP)
        version?.let { request.header(StrideHeaders.APP, it.headerValue) }
        return chain.proceed(request.build())
    }
}
