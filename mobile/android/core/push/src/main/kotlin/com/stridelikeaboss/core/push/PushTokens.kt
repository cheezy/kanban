package com.stridelikeaboss.core.push

/** Where the device's push token comes from; [FirebasePushTokens] is the app's one, and tests pass a fake. */
internal interface PushTokens {
    /** The token, or null when there is none to be had just now. */
    suspend fun current(): String?

    /**
     * Starts deleting the token, without waiting for it; the next [current] is
     * a new one. Calls [done] once it is gone, and never when that fails.
     */
    fun delete(done: () -> Unit = {})

    /** Waits for the last [delete], and says whether it is worth no other try. */
    suspend fun deleted(): Boolean
}
