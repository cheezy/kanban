package com.stridelikeaboss.feature.agents

import android.icu.text.RelativeDateTimeFormatter
import android.icu.text.RelativeDateTimeFormatter.RelativeDateTimeUnit
import java.time.Duration
import java.util.Locale

/**
 * When an agent was last active, in its largest whole unit, as the iOS app's
 * named relative time says it ("now", "yesterday", "22 minutes ago"). A time
 * after the minute shown, from a clock running ahead, reads as now.
 */
internal object LastActive {
    fun time(time: RelativeTime, locale: Locale): String {
        val seconds = Duration.between(time.at, time.now).seconds.coerceAtLeast(0)
        val (amount, unit) = largestUnit(seconds)
        return RelativeDateTimeFormatter.getInstance(locale).format(-amount.toDouble(), unit)
    }

    /** [seconds] in the largest unit that holds at least one of it. */
    fun largestUnit(seconds: Long): Pair<Long, RelativeDateTimeUnit> {
        val days = seconds / SECONDS_PER_DAY
        return when {
            seconds < SECONDS_PER_MINUTE -> seconds to RelativeDateTimeUnit.SECOND
            seconds < SECONDS_PER_HOUR -> seconds / SECONDS_PER_MINUTE to RelativeDateTimeUnit.MINUTE
            seconds < SECONDS_PER_DAY -> seconds / SECONDS_PER_HOUR to RelativeDateTimeUnit.HOUR
            days < DAYS_PER_WEEK -> days to RelativeDateTimeUnit.DAY
            days < DAYS_PER_MONTH -> days / DAYS_PER_WEEK to RelativeDateTimeUnit.WEEK
            days < DAYS_PER_YEAR -> days / DAYS_PER_MONTH to RelativeDateTimeUnit.MONTH
            else -> days / DAYS_PER_YEAR to RelativeDateTimeUnit.YEAR
        }
    }

    private const val SECONDS_PER_MINUTE = 60L
    private const val SECONDS_PER_HOUR = 60 * SECONDS_PER_MINUTE
    private const val SECONDS_PER_DAY = 24 * SECONDS_PER_HOUR
    private const val DAYS_PER_WEEK = 7L
    private const val DAYS_PER_MONTH = 30L
    private const val DAYS_PER_YEAR = 365L
}
