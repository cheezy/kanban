package com.stridelikeaboss.app.push

import com.stridelikeaboss.core.push.PushRegistration

/** Keeps each call that changes the device's push token, and never the token. */
internal class RecordingPushRegistration : PushRegistration {
    val calls = mutableListOf<String>()

    override suspend fun register() {
        calls += "register"
    }

    override fun registerInBackground() {
        calls += "register in the background"
    }

    override fun onNewToken(token: String) {
        calls += "new token"
    }

    override suspend fun unregister() {
        calls += "unregister"
    }

    override suspend fun forget() {
        calls += "forget"
    }
}
