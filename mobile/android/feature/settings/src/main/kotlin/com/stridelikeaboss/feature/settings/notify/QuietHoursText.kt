package com.stridelikeaboss.feature.settings.notify

import android.icu.util.TimeZone
import android.text.format.DateFormat
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * The quiet hours in words. The times are clock times in their zone already, so
 * they are formatted as they are and never converted.
 */
internal object QuietHoursText {
    /** [time] as the locale writes it on the clock the person chose in Android's settings. */
    fun time(time: LocalTime, locale: Locale, is24Hour: Boolean): String {
        val pattern = DateFormat.getBestDateTimePattern(locale, if (is24Hour) "Hm" else "hm")
        return DateTimeFormatter.ofPattern(pattern, locale).format(time)
    }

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
