package com.stridelikeaboss.feature.settings.notify

import android.icu.util.TimeZone
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/**
 * The quiet hours in words. The times are clock times in their zone already, so
 * they are formatted as they are and never converted.
 */
internal object QuietHoursText {
    /** [time] as the locale writes a short time. */
    fun time(time: LocalTime, locale: Locale): String =
        DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale).format(time)

    /** The zone's name the year round, as "United Kingdom Time", or its id when this Android does not know it. */
    fun zone(id: String, locale: Locale): String {
        val zone = TimeZone.getTimeZone(id)
        return if (zone.id == TimeZone.UNKNOWN_ZONE_ID) {
            id
        } else {
            zone.getDisplayName(false, TimeZone.LONG_GENERIC, locale)
        }
    }
}
