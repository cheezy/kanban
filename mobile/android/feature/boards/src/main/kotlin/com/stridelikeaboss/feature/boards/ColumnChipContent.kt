package com.stridelikeaboss.feature.boards

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.BoardColumn
import java.text.NumberFormat
import java.util.Locale

/** A column's chip: its name, the count it shows (none on Done) and whether it is the chosen column. */
@Immutable
internal data class ColumnChipContent(val column: BoardColumn, val label: Int, val count: Int?, val chosen: Boolean)

/** How a chip lays out its label and count, and the count in the reader's digits. */
internal object ChipLayout {
    /** From the design's extra-large text a chip puts its count under its label. */
    private const val STACK_SCALE = 1.5f

    fun stacks(fontScale: Float): Boolean = fontScale >= STACK_SCALE

    fun count(count: Int, locale: Locale): String = NumberFormat.getIntegerInstance(locale).format(count)
}
