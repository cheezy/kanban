package com.stridelikeaboss.feature.settings

import android.content.Context
import android.text.format.DateFormat
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.util.Locale
import java.util.TimeZone

/** How this device tells the time: the person's 12- or 24-hour setting, and where the device is. */
internal data class SettingsClock(val is24Hour: Boolean, val zone: TimeZone) {
    /** The day of [instant] here with its year, as "11 Nov 2026". */
    fun day(instant: Instant, locale: Locale): String =
        DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, "yMMMd"), locale)
            .withZone(zone.toZoneId())
            .format(instant)

    companion object {
        /** The clock as the person has set it now. */
        fun of(context: Context): SettingsClock =
            SettingsClock(is24Hour = DateFormat.is24HourFormat(context), zone = TimeZone.getDefault())
    }
}
