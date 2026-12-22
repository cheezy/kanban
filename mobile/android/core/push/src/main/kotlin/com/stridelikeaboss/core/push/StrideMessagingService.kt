package com.stridelikeaboss.core.push

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject

/**
 * Firebase's way into the app: it hands a new push token to
 * [PushRegistration], which decides whether to send it, and draws the
 * widgets again when a message comes.
 */
@AndroidEntryPoint
internal class StrideMessagingService : FirebaseMessagingService() {
    @Inject
    lateinit var push: PushRegistration

    @Inject
    lateinit var widgets: WidgetRefresher

    /** Firebase's newer callback gives an installation id, which the server does not address pushes by. */
    @Suppress("OVERRIDE_DEPRECATION")
    override fun onNewToken(token: String) {
        push.onNewToken(token)
    }

    /**
     * A message that carries a notification reaches this only while the app is
     * in front: in the background Android shows it by itself, and the widget
     * waits for its own work or the next open.
     */
    override fun onMessageReceived(message: RemoteMessage) {
        widgets.refresh()
    }
}
