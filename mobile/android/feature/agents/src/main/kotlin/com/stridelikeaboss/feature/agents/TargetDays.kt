package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

/** A target's calendar date, written in the reader's language when the row shows it. */
@Immutable
internal data class CalendarDay(val day: LocalDate)

/**
 * A calendar date as the locale writes it ("Dec 15, 2026"). A [LocalDate]
 * holds no time and no zone, so it reads as the same day in every zone, as
 * the iOS app's UTC formatting keeps it.
 */
internal object TargetDays {
    fun format(day: CalendarDay, locale: Locale): String =
        DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale).format(day.day)
}
