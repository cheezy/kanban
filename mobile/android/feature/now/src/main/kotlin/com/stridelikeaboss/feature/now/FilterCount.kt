package com.stridelikeaboss.feature.now

import java.text.NumberFormat
import java.util.Locale

/** A filter chip's count in the locale's digits and grouping. */
internal object FilterCount {
    fun text(count: Int, locale: Locale): String = NumberFormat.getIntegerInstance(locale).format(count)
}
