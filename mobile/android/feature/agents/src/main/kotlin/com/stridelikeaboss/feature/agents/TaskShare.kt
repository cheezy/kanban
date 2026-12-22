package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import java.math.BigDecimal
import java.math.RoundingMode
import java.text.NumberFormat
import java.util.Locale

/** The share of tasks done, written as the reader's language writes a percent. */
@Immutable
internal data class TaskShare(val done: Int, val total: Int)

/** A share as a whole percent, a half rounded up as the board's 15 of 24 reads 63%, and 0 with no tasks. */
internal object TaskShares {
    fun format(share: TaskShare, locale: Locale): String {
        val part = if (share.total == 0) BigDecimal.ZERO else quotient(share)
        return NumberFormat.getPercentInstance(locale).format(part)
    }

    private fun quotient(share: TaskShare): BigDecimal =
        BigDecimal(share.done).divide(BigDecimal(share.total), PERCENT_SCALE, RoundingMode.HALF_UP)

    /** Two places of a share are its whole percent. */
    private const val PERCENT_SCALE = 2
}
