package com.stridelikeaboss.feature.agents

import android.icu.text.MeasureFormat
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.designsystem.component.ElapsedTime
import java.time.Duration
import java.time.Instant
import java.util.Locale

/** How long a task has been in its column at [now]: "9m" on screen, "9 minutes" when [spoken]. */
@Immutable
internal data class ColumnTime(val since: Instant, val now: Instant, val spoken: Boolean = false)

/** A column time in the reader's language; one from a clock running ahead reads as no time. */
internal object ColumnTimes {
    fun format(time: ColumnTime, locale: Locale): String {
        val width = if (time.spoken) MeasureFormat.FormatWidth.WIDE else MeasureFormat.FormatWidth.NARROW
        return ElapsedTime.text(Duration.between(time.since, time.now), locale, width)
    }
}
