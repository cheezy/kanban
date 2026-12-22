package com.stridelikeaboss.core.push

import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import com.stridelikeaboss.core.designsystem.R as DesignR

/** The intent that opens the app at a push's keys. The app gives it, since its activity is not this module's. */
public fun interface TapIntents {
    /** An intent to the app's own activity, by name. Two sets of keys give two that Android tells apart. */
    public fun intent(keys: RouteKeys): Intent
}

/** Builds what Android draws for a push. It adds no text but the event's name and the action's label. */
internal class PushNotificationFactory(private val context: Context, private val taps: TapIntents) {
    fun notification(message: PushMessage): Notification {
        val tap = tap(message.keys)
        return builder(message.kind)
            .setContentTitle(message.title)
            .setContentText(message.body)
            .setSubText(NotificationChannels.nameFor(context, message.kind))
            .setContentIntent(tap)
            .setAutoCancel(true)
            .addAction(action(message.kind, tap))
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion(message.kind))
            .apply {
                // The server puts one fact on a line, and the plain form shows a single line.
                message.body?.let { body -> setStyle(Notification.BigTextStyle().bigText(body)) }
                message.count?.let(::setNumber)
            }
            .build()
    }

    /**
     * What a locked phone shows when the person hides sensitive content: the
     * event's name. Nothing of the push goes in, since a title can name a
     * task or a target.
     */
    private fun publicVersion(kind: NotificationKind?): Notification =
        builder(kind).setContentTitle(NotificationChannels.nameFor(context, kind)).build()

    private fun builder(kind: NotificationKind?) = Notification.Builder(context, NotificationChannels.idFor(kind))
        .setSmallIcon(DesignR.drawable.ic_notification)
        .setColor(context.getColor(DesignR.color.stride_orange_ink))
        .setShowWhen(true)

    /** The one action, which opens the app as a tap does. No notification approves anything. */
    private fun action(kind: NotificationKind?, tap: PendingIntent): Notification.Action {
        val label = context.getString(kind?.action ?: DesignR.string.notify_action_open)
        return Notification.Action.Builder(null as Icon?, label, tap).build()
    }

    private fun tap(keys: RouteKeys): PendingIntent = PendingIntent.getActivity(
        context,
        0,
        taps.intent(keys),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )
}
