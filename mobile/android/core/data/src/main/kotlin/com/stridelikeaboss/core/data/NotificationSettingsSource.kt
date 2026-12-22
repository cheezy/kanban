package com.stridelikeaboss.core.data

/** The person's push settings on the server; tests pass a fake. */
public interface NotificationSettingsSource {
    /** The settings the server holds, or null when it gave no answer the app can use. */
    public suspend fun load(): NotificationPreferences?

    /** Saves [choice], and says whether the server took it. */
    public suspend fun save(choice: NotificationChoice): Boolean
}
