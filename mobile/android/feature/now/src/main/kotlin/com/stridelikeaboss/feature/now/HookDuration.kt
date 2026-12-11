package com.stridelikeaboss.feature.now

import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import java.time.Duration
import java.util.Locale

/**
 * How long a hook ran, as the iOS app's card says it: its largest unit and
 * the next one when that is not zero, to the nearest second, "48s" or
 * "1m 12s" in the locale's narrow form.
 */
internal object HookDuration {
    fun text(duration: Duration, locale: Locale): String {
        val seconds = ((duration.toMillis().coerceAtLeast(0) + MILLIS_PER_SECOND / 2) / MILLIS_PER_SECOND)
        val parts = listOf(
            Measure(seconds / SECONDS_PER_HOUR, MeasureUnit.HOUR),
            Measure(seconds % SECONDS_PER_HOUR / SECONDS_PER_MINUTE, MeasureUnit.MINUTE),
            Measure(seconds % SECONDS_PER_MINUTE, MeasureUnit.SECOND)
        )
        val largest = parts.indexOfFirst { part -> part.number.toLong() != 0L }.takeIf { it >= 0 } ?: parts.lastIndex
        val shown = parts.subList(largest, minOf(largest + MAX_UNITS, parts.size))
            .filterIndexed { index, part -> index == 0 || part.number.toLong() != 0L }
        return MeasureFormat.getInstance(locale, MeasureFormat.FormatWidth.NARROW).formatMeasures(*shown.toTypedArray())
    }

    private const val MILLIS_PER_SECOND = 1_000L
    private const val SECONDS_PER_MINUTE = 60L
    private const val SECONDS_PER_HOUR = 3_600L
    private const val MAX_UNITS = 2
}
