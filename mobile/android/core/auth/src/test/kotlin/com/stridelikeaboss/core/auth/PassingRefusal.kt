package com.stridelikeaboss.core.auth

/** Stands in for android.security.KeyStoreException with isTransientFailure set. */
internal class PassingRefusal : Exception()

internal fun isPassingRefusal(cause: Throwable): Boolean = cause is PassingRefusal
