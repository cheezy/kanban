package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.NotificationSettings
import com.stridelikeaboss.core.network.generated.models.NotificationSettingsUpdate
import java.time.LocalTime

/**
 * The push settings over `GET` and `PUT /api/me/notification_settings`. It
 * keeps no offline copy: a save sends a time zone only when the server holds
 * none, and an old copy could say so wrongly.
 */
public class NotificationSettingsRepository internal constructor(private val api: StrideApi) :
    NotificationSettingsSource {
    override suspend fun load(): NotificationPreferences? =
        apiCall({ api.getMyNotificationSettings().`data`.toPreferences() }) { null }

    override suspend fun save(choice: NotificationChoice): Boolean = apiCall({
        api.updateMyNotificationSettings(choice.toUpdate())
        true
    }) { false }

    public companion object {
        /** The app's repository over its one API client. */
        public fun create(api: StrideApi): NotificationSettingsRepository = NotificationSettingsRepository(api)
    }
}

/** A mode the app does not know reads as the quieter one, so it never turns more pushes on. */
private fun NotificationSettings.toPreferences(): NotificationPreferences = NotificationPreferences(
    mode = if (mode == NotificationSettings.Mode.every) NotifyMode.EVERY else NotifyMode.DECISIONS,
    quietHoursEnabled = quietHoursEnabled,
    quietStart = LocalTime.parse(quietStart),
    quietEnd = LocalTime.parse(quietEnd),
    timeZone = timeZone
)

private fun NotificationChoice.toUpdate(): NotificationSettingsUpdate = NotificationSettingsUpdate(
    mode = when (mode) {
        NotifyMode.DECISIONS -> NotificationSettingsUpdate.Mode.decisions
        NotifyMode.EVERY -> NotificationSettingsUpdate.Mode.every
    },
    quietHoursEnabled = quietHoursEnabled,
    timeZone = timeZone
)
