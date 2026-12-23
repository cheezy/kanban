package com.stridelikeaboss.feature.now

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The row under the top app bar on the AndroidMain board, the summary of
 * [state]'s counts; the dot beside the working agents is decoration.
 */
@Composable
internal fun NowHeader(state: NowUiState, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    val counts = state.counts
    // A flow row keeps the board's one row while both fit, and moves the
    // agents under the summary when a large font needs the whole width.
    FlowRow(
        modifier = modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 12.dp),
        horizontalArrangement = SpaceBetweenWithGap,
        verticalArrangement = Arrangement.spacedBy(4.dp),
        itemVerticalAlignment = Alignment.CenterVertically
    ) {
        val waiting = pluralStringResource(DesignR.plurals.goal_waiting_on_you, counts.waiting, counts.waiting)
        Text(
            text = if (state.showsHeldUp) {
                val heldUp = pluralStringResource(DesignR.plurals.now_held_up, counts.heldUp, counts.heldUp)
                stringResource(DesignR.string.now_header_summary, waiting, heldUp)
            } else {
                waiting
            },
            color = colors.ink2,
            style = MaterialTheme.typography.bodyMedium.wrapping()
        )
        if (state.showsAgentsWorking) {
            Row(
                modifier = Modifier.semantics(mergeDescendants = true) {},
                horizontalArrangement = Arrangement.spacedBy(5.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(Modifier.size(textScaled(LIVE_DOT)).background(colors.stDone, CircleShape))
                Text(
                    text = pluralStringResource(
                        DesignR.plurals.now_agents_working,
                        counts.agentsWorking,
                        counts.agentsWorking
                    ),
                    color = colors.stDone,
                    style = StrideTextStyles.live.wrapping()
                )
            }
        }
    }
}

/**
 * The board's row, `justify-content: space-between` with `gap: 12px`: the
 * flow row breaks a line by the 12 dp spacing, so the two parts share a line
 * only while at least 12 dp still parts them.
 */
private val SpaceBetweenWithGap = object : Arrangement.Horizontal {
    override val spacing: Dp = 12.dp

    override fun Density.arrange(
        totalSize: Int,
        sizes: IntArray,
        layoutDirection: LayoutDirection,
        outPositions: IntArray
    ) = with(Arrangement.SpaceBetween) { arrange(totalSize, sizes, layoutDirection, outPositions) }
}

private const val LIVE_DOT = 7f
