package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideColors
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The design's `.bar`: a goal's tasks as pieces in the status colours, done,
 * in review, in progress, blocked and to do, which TalkBack reads in words
 * ([ProgressCounts.reading]). Blocked is the iOS app's addition to the
 * design. With no tasks it draws one empty piece and reads "No tasks yet".
 *
 * Where a row already reads the same counts, wrap the bar in
 * `Box(Modifier.clearAndSetSemantics {})` so they are not read twice.
 */
@Composable
public fun StrideProgressBar(counts: ProgressCounts, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    val resources = LocalResources.current
    val locale = currentLocale()
    val reading = remember(counts, resources, locale) { counts.reading(resources, locale) }
    val fraction = counts.doneFraction
    Canvas(
        modifier =
            modifier
                .fillMaxWidth()
                .height(8.dp)
                .clearAndSetSemantics {
                    stateDescription = reading
                    progressBarRangeInfo = ProgressBarRangeInfo(fraction, 0f..1f)
                }
    ) {
        val gap = GAP.dp.toPx()
        val pieces = counts.pieces
        var start = 0f
        pieces.zip(ProgressSegment.widths(pieces, size.width, gap)) { segment, width ->
            piece(segment.kind, start, width, colors)
            start += width + gap
        }
    }
}

private fun DrawScope.piece(kind: ProgressSegment.Kind, start: Float, width: Float, colors: StrideColors) {
    val radius = CornerRadius(RADIUS.dp.toPx())
    drawRoundRect(
        kind.fill(colors),
        topLeft = Offset(start, 0f),
        size = Size(width, size.height),
        cornerRadius = radius
    )
    if (kind.outlined) {
        val stroke = 1.dp.toPx()
        drawRoundRect(
            color = colors.line2,
            topLeft = Offset(start + stroke / 2, stroke / 2),
            size = Size((width - stroke).coerceAtLeast(0f), size.height - stroke),
            cornerRadius = radius,
            style = Stroke(stroke)
        )
    }
}

private const val GAP = 3
private const val RADIUS = 2
