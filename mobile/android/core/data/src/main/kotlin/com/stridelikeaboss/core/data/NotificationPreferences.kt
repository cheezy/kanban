package com.stridelikeaboss.core.data

import java.time.LocalTime

/** Which events send a push: only those that block work, or every one. */
public enum class NotifyMode { DECISIONS, EVERY }

/**
 * The person's push settings as the server holds them. The quiet hours are
 * clock times in [timeZone], an IANA name that is null until a device or a
 * change gives the server one.
 */
public data class NotificationPreferences(
    val mode: NotifyMode,
    val quietHoursEnabled: Boolean,
    val quietStart: LocalTime,
    val quietEnd: LocalTime,
    val timeZone: String?
)

/** What the notifications prompt saves; a null [timeZone] is left out, so the server keeps its own. */
public data class NotificationChoice(val mode: NotifyMode, val quietHoursEnabled: Boolean, val timeZone: String?)
