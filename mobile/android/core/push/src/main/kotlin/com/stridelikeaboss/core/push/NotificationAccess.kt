package com.stridelikeaboss.core.push

import android.app.NotificationManager
import android.content.Context
import android.os.Build

/** What Android says about showing this app's notifications; tests pass a fake. */
public interface NotificationAccess {
    /** Whether this Android asks the person for a permission first, as 13 and later do. */
    public val asksPermission: Boolean

    /** Whether Android shows the app's notifications now. */
    public fun enabled(): Boolean
}

/**
 * Android's own answer. Its notification switch for the app is off without the
 * permission too, so [enabled] covers both.
 */
public class SystemNotificationAccess(context: Context, sdk: Int = Build.VERSION.SDK_INT) : NotificationAccess {
    private val manager = context.getSystemService(NotificationManager::class.java)

    override val asksPermission: Boolean = sdk >= Build.VERSION_CODES.TIRAMISU

    override fun enabled(): Boolean = manager.areNotificationsEnabled()
}
