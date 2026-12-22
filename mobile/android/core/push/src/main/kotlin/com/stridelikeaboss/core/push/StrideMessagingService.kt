package com.stridelikeaboss.core.push

import com.google.firebase.messaging.FirebaseMessagingService
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject

/** Firebase's way into the app: it hands a new push token to [PushRegistration], which decides whether to send it. */
@AndroidEntryPoint
internal class StrideMessagingService : FirebaseMessagingService() {
    @Inject
    lateinit var push: PushRegistration

    /** Firebase's newer callback gives an installation id, which the server does not address pushes by. */
    @Suppress("OVERRIDE_DEPRECATION")
    override fun onNewToken(token: String) {
        push.onNewToken(token)
    }
}
