package com.stridelikeaboss.core.push

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject
import kotlinx.coroutines.runBlocking // lesson-ok: Firebase calls onMessageReceived on its own worker thread

/**
 * Firebase's way into the app: it hands a new push token to
 * [PushRegistration], which decides whether to send it, and a message to
 * [PushNotifier], and has the widgets drawn again.
 */
@AndroidEntryPoint
internal class StrideMessagingService : FirebaseMessagingService() {
    @Inject
    lateinit var push: PushRegistration

    @Inject
    lateinit var widgets: WidgetRefresher

    @Inject
    lateinit var notifier: PushNotifier

    /** Firebase's newer callback gives an installation id, which the server does not address pushes by. */
    @Suppress("OVERRIDE_DEPRECATION")
    override fun onNewToken(token: String) {
        push.onNewToken(token)
    }

    /**
     * The server sends data alone, so every message comes here, in the
     * background too. Firebase holds the phone awake only until this returns,
     * so it waits for the notification to be drawn.
     */
    override fun onMessageReceived(message: RemoteMessage) {
        widgets.refresh()
        // lesson-ok: not the main thread; Firebase gives each message its own worker and twenty seconds
        runBlocking { notifier.show(message.data, message.messageId) }
    }
}
