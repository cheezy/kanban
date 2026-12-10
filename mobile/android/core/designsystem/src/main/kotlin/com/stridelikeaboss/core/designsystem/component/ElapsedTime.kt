package com.stridelikeaboss.core.designsystem.component

import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import java.time.Duration
import java.util.Locale

/**
 * How long something has waited, in its largest whole unit of days, hours
 * and minutes, as the iOS app's `ElapsedTime` says it: "2m" on screen
 * ([MeasureFormat.FormatWidth.NARROW]) and "2 minutes" to TalkBack
 * ([MeasureFormat.FormatWidth.WIDE]). A negative wait is none.
 */
internal object ElapsedTime {
    internal fun text(waited: Duration, locale: Locale, width: MeasureFormat.FormatWidth): String {
        val minutes = waited.toMinutes().coerceAtLeast(0)
        val measure =
            when {
                minutes >= MINUTES_PER_DAY -> Measure(minutes / MINUTES_PER_DAY, MeasureUnit.DAY)
                minutes >= MINUTES_PER_HOUR -> Measure(minutes / MINUTES_PER_HOUR, MeasureUnit.HOUR)
                else -> Measure(minutes, MeasureUnit.MINUTE)
            }
        return MeasureFormat.getInstance(locale, width).format(measure)
    }

    private const val MINUTES_PER_HOUR = 60L
    private const val MINUTES_PER_DAY = 24 * MINUTES_PER_HOUR
}
