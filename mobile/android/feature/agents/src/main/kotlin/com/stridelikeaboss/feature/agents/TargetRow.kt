package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.StrideProgressBar
import com.stridelikeaboss.core.designsystem.component.TonePill
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping
import kotlin.math.roundToInt

/**
 * The board's target `.li`, full bleed: the name with its pills, the progress
 * bar, then the dates and the counts, read by TalkBack as one. A row that
 * opens is a button with a chevron; any other is plain text.
 */
@Composable
internal fun TargetRow(row: TargetRowContent, onOpen: (TargetRowContent) -> Unit, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    val opens = if (row.opens) Modifier.clickable(role = Role.Button) { onOpen(row) } else Modifier
    Column(
        modifier = modifier
            .fillMaxWidth()
            .bleed(LIST_PADDING)
            .then(opens)
            .semantics(mergeDescendants = true) {}
            .testTag(if (row.opens) AgentsTags.TARGET_OPENS else AgentsTags.TARGET)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(7.dp)
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            StackingRow(Modifier.weight(1f)) {
                Text(
                    text = row.name,
                    color = MaterialTheme.colorScheme.onSurface,
                    style = StrideTextStyles.targetName.wrapping()
                )
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    row.pills.forEach { pill -> TonePill(text = stringResource(pill.label), tone = pill.tone) }
                }
            }
            if (row.opens) {
                Icon(
                    painterResource(R.drawable.ic_targets_chevron),
                    contentDescription = null,
                    tint = colors.ink3,
                    modifier = Modifier.size(textScaled(CHEVRON))
                )
            }
        }
        Box(Modifier.clearAndSetSemantics {}) { StrideProgressBar(row.progress, Modifier.fillMaxWidth()) }
        StackingRow {
            Text(text = agentsString(row.dates), color = colors.ink3, style = StrideTextStyles.targetMeta.wrapping())
            Text(
                text = agentsString(row.counts),
                color = colors.ink3,
                style = StrideTextStyles.targetMeta.copy(fontFeatureSettings = TABULAR).wrapping()
            )
        }
    }
}

/**
 * The leading text and the trailing part on one row, the text taking what the
 * trailing part leaves; or, when that is less than the text's longest word or
 * than its [leastShare] of the row, as the largest German text makes it, the
 * trailing part under the text.
 */
@Composable
internal fun StackingRow(modifier: Modifier = Modifier, leastShare: Float = 0f, content: @Composable () -> Unit) {
    Layout(content = content, modifier = modifier.fillMaxWidth()) { measurables, constraints ->
        val (leading, trailing) = measurables
        val gap = GAP.roundToPx()
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val trailingPlaceable = trailing.measure(loose)
        val width = constraints.maxWidth
        val besideTrailing = width - trailingPlaceable.width - gap
        val leastWidth = maxOf((width * leastShare).roundToInt(), leading.minIntrinsicWidth(constraints.maxHeight))
        val oneRow = besideTrailing >= leastWidth
        val leadingWidth = if (oneRow) besideTrailing else width
        val leadingPlaceable = leading.measure(loose.copy(minWidth = leadingWidth, maxWidth = leadingWidth))
        val height =
            if (oneRow) {
                maxOf(leadingPlaceable.height, trailingPlaceable.height)
            } else {
                leadingPlaceable.height + gap + trailingPlaceable.height
            }
        layout(width, height) {
            if (oneRow) {
                val centre = Alignment.CenterVertically
                leadingPlaceable.placeRelative(0, centre.align(leadingPlaceable.height, height))
                trailingPlaceable.placeRelative(
                    width - trailingPlaceable.width,
                    centre.align(trailingPlaceable.height, height)
                )
            } else {
                leadingPlaceable.placeRelative(0, 0)
                trailingPlaceable.placeRelative(0, leadingPlaceable.height + gap)
            }
        }
    }
}

/** Lays the row [by] past each side of its slot, as the board's `margin: 0 -16px` takes it to the screen's edges. */
internal fun Modifier.bleed(by: Dp): Modifier = layout { measurable, constraints ->
    val extra = (by * 2).roundToPx()
    val placeable = measurable.measure(
        constraints.copy(
            minWidth = constraints.minWidth + extra,
            maxWidth =
                constraints.maxWidth + extra
        )
    )
    layout(constraints.maxWidth, placeable.height) { placeable.placeRelative(-by.roundToPx(), 0) }
}

private const val CHEVRON = 14f
private val GAP = 8.dp

/** Digits of one width, as the boards' `tabular-nums`. */
internal const val TABULAR = "tnum"

/** The Agents and Target lists' side padding, which a target's or a goal's row bleeds through. */
internal val LIST_PADDING = 16.dp
