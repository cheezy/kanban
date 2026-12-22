package com.stridelikeaboss.core.push

import android.app.NotificationManager
import android.content.Context
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.TokenStoreException

/**
 * Shows the pushes that arrive and takes them away again. A notification goes
 * by its push's collapse id, so a later push about the same thing takes the
 * place of the earlier one.
 */
public class PushNotifier(context: Context, private val session: SessionTokens, taps: TapIntents) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val factory = PushNotificationFactory(context, taps)

    /**
     * Shows the push [data] holds. A push can come after a sign-out, until
     * the token is deleted, and it is the last person's: none shows without a
     * session. The second look catches one that ended while it was drawn.
     */
    internal suspend fun show(data: Map<String, String>, messageId: String?) {
        val message = PushMessage.of(data, messageId)
        if (message.silent || signedOut()) return
        val tag = message.keys.collapseId
        manager.notify(tag, ID, factory.notification(message))
        if (signedOut()) manager.cancel(tag, ID)
    }

    /**
     * Takes away the notification a tap with [keys] was on, since Android
     * leaves it up when the person uses its action. A widget's row names none.
     */
    public fun dismiss(keys: RouteKeys) {
        keys.collapseId?.let { tag -> manager.cancel(tag, ID) }
    }

    /** Takes every notification away, as the end of a session does. */
    public fun clear() {
        manager.cancelAll()
    }

    /** A store that cannot be read now was not cleared, so its person is still signed in. */
    private suspend fun signedOut(): Boolean = try {
        session.read() == null
    } catch (_: TokenStoreException) {
        false
    }

    internal companion object {
        const val ID = 1
    }
}
