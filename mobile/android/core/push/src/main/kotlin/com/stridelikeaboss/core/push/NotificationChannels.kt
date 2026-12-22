package com.stridelikeaboss.core.push

import android.app.NotificationChannel
import android.app.NotificationChannelGroup
import android.app.NotificationManager
import android.content.Context
import com.stridelikeaboss.core.designsystem.R as DesignR

/** The channels the person mutes in Android's settings, one for each [NotificationKind] and one for the rest. */
public object NotificationChannels {
    /** The channel of a push whose kind this app does not know, as a newer server can send. */
    internal const val OTHER: String = "other"

    /**
     * Makes the channels, before any push comes. Again, it only renames them,
     * since Android keeps the person's mute: it runs at each start and when the
     * language changes.
     */
    public fun create(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannelGroups(
            NotificationGroup.entries.map { group ->
                NotificationChannelGroup(group.id, context.getString(group.title))
            }
        )
        manager.createNotificationChannels(NotificationKind.entries.map { kind -> channel(context, kind) })
        manager.createNotificationChannel(
            NotificationChannel(OTHER, nameFor(context, null), NotificationManager.IMPORTANCE_DEFAULT)
        )
    }

    internal fun idFor(kind: NotificationKind?): String = kind?.push ?: OTHER

    /** The channel's name, which a notification's header shows as well. */
    internal fun nameFor(context: Context, kind: NotificationKind?): String =
        context.getString(kind?.title ?: DesignR.string.notify_channel_other)

    private fun channel(context: Context, kind: NotificationKind) =
        NotificationChannel(idFor(kind), nameFor(context, kind), kind.group.importance).apply {
            description = context.getString(kind.detail)
            group = kind.group.id
        }
}
