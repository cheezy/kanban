package com.stridelikeaboss.app.widget

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp

/**
 * Picks the layout for a size and drops what does not fit in it. A widget
 * cannot grow or scroll, so at a large font size the logo goes, then the note,
 * then rows from the end, rather than a line being cut off.
 */
internal class DecisionsWidgetFit(private val measure: DecisionsWidgetMeasure) {
    /** [face] with as much of it as [size] holds. */
    fun fit(face: DecisionsWidgetFace, size: DpSize): DecisionsWidgetFace {
        val room = size.height - INSET * 2
        val choices = choices(face)
        return choices.firstOrNull { choice -> height(choice, size.width - INSET * 2) <= room } ?: choices.last()
    }

    /** The count outlives its label on small, and the title the rows on medium. */
    private fun choices(face: DecisionsWidgetFace): List<DecisionsWidgetFace> {
        val noLogo = face.copy(showsLogo = false)
        val noNote = noLogo.copy(note = null)
        val less = when (face.layout) {
            DecisionsWidgetLayout.SMALL -> listOf(noNote.copy(showsHeading = face.count == null))

            DecisionsWidgetLayout.MEDIUM -> face.rows.indices.reversed().map { rows ->
                noNote.copy(rows = face.rows.take(rows))
            }
        }
        return listOf(face, noLogo, noNote) + less
    }

    private fun height(face: DecisionsWidgetFace, width: Dp): Dp = when (face.layout) {
        DecisionsWidgetLayout.SMALL -> smallHeight(face, width)
        DecisionsWidgetLayout.MEDIUM -> mediumHeight(face, width)
    }

    private fun smallHeight(face: DecisionsWidgetFace, width: Dp): Dp = logo(face) +
        height(face.count, DecisionsWidgetType.SMALL_COUNT, width) +
        height(face.heading.takeIf { face.showsHeading }, DecisionsWidgetType.HEADING, width) +
        height(face.note, DecisionsWidgetType.NOTE, width)

    private fun mediumHeight(face: DecisionsWidgetFace, width: Dp): Dp {
        val note = if (face.note == null) 0.dp else GAP + height(face.note, DecisionsWidgetType.NOTE, width)
        return header(face, width) + face.rows.fold(note) { sum, row -> sum + row(row, width) }
    }

    private fun header(face: DecisionsWidgetFace, width: Dp): Dp {
        val logo = if (face.showsLogo) LOGO + GAP else 0.dp
        val count = face.count?.let { count -> GAP + measure.width(count, DecisionsWidgetType.MEDIUM_COUNT) } ?: 0.dp
        return maxOf(
            logo(face),
            height(face.count, DecisionsWidgetType.MEDIUM_COUNT, width),
            height(face.heading, DecisionsWidgetType.HEADING, width - logo - count)
        )
    }

    /** A row's words stay on one line, so only the taller of its two texts counts. */
    private fun row(row: DecisionsWidgetRow, width: Dp): Dp = GAP + BORDER + ROW_PADDING * 2 + maxOf(
        height(row.identifier, DecisionsWidgetType.IDENTIFIER, width),
        height(ONE_LINE, DecisionsWidgetType.ROW, width)
    )

    private fun logo(face: DecisionsWidgetFace): Dp = if (face.showsLogo) LOGO else 0.dp

    private fun height(text: String?, type: DecisionsWidgetType, width: Dp): Dp =
        text?.let { measure.height(it, type, width) } ?: 0.dp

    companion object {
        // The sizes and gaps of the Surfaces artboard.
        val BORDER: Dp = 1.dp
        val PADDING: Dp = 16.dp
        val LOGO: Dp = 22.dp
        val DOT: Dp = 7.dp
        val GAP: Dp = 8.dp
        val ROW_PADDING: Dp = 4.dp

        /** The narrowest medium widget: a row needs room for its identifier and its words. */
        val MEDIUM_WIDTH: Dp = 250.dp

        private val INSET = BORDER + PADDING
        private const val ONE_LINE = "W"

        /**
         * The sizes Glance draws ahead, of which the launcher shows the largest
         * that fits, so 164 and 172 are the artboard's own heights. Android
         * takes 16 at most.
         */
        val SIZES: Set<DpSize> =
            sizes(widths = listOf(110.dp, 150.dp), heights = listOf(110.dp, 140.dp, 164.dp, 200.dp)) +
                sizes(widths = listOf(MEDIUM_WIDTH, 320.dp), heights = listOf(110.dp, 140.dp, 172.dp, 200.dp))

        /** A widget between the two sizes has no room for rows, so it takes the small layout. */
        fun layout(size: DpSize): DecisionsWidgetLayout =
            if (size.width >= MEDIUM_WIDTH) DecisionsWidgetLayout.MEDIUM else DecisionsWidgetLayout.SMALL

        private fun sizes(widths: List<Dp>, heights: List<Dp>): Set<DpSize> =
            widths.flatMap { width -> heights.map { height -> DpSize(width, height) } }.toSet()
    }
}
