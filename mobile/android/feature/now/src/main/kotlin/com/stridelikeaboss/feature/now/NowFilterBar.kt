package com.stridelikeaboss.feature.now

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The board's `nav.seg` on Android: 32 dp filter chips with their counts,
 * wrapping onto a second line when the labels do not fit, as in German at 200%.
 */
@Composable
internal fun NowFilterBar(state: NowUiState, onSelect: (NowFilter) -> Unit, modifier: Modifier = Modifier) {
    // A chip lays out at the board's 32 dp, 8 dp from the next one; Compose
    // still gives each 48 dp of touch area around it.
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
        FlowRow(
            modifier = modifier.selectableGroup(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            NowFilter.entries.forEach { filter ->
                FilterChip(
                    filter = filter,
                    count = state.count(filter),
                    selected = state.isSelected(filter),
                    enabled = state.canSelect(filter),
                    onClick = { onSelect(filter) }
                )
            }
        }
    }
}

@Composable
private fun FilterChip(filter: NowFilter, count: Int, selected: Boolean, enabled: Boolean, onClick: () -> Unit) {
    val colors = StrideTheme.colors
    val locale = currentLocale()
    val countText = remember(count, locale) { FilterCount.text(count, locale) }
    val ink = when {
        selected -> colors.strideOrangeInk
        enabled -> colors.ink2
        else -> colors.ink3
    }
    Surface(
        selected = selected,
        onClick = onClick,
        enabled = enabled,
        modifier = Modifier.semantics { role = Role.Tab },
        shape = MaterialTheme.shapes.small,
        color = if (selected) colors.strideOrangeSoft else Color.Transparent,
        contentColor = ink,
        border = if (selected) null else BorderStroke(1.dp, colors.lineInput)
    ) {
        Row(
            modifier = Modifier.defaultMinSize(minHeight = CHIP_HEIGHT).padding(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(text = stringResource(filter.label), color = ink, style = StrideTextStyles.segment.wrapping())
            Text(
                text = countText,
                color = if (selected) colors.strideOrangeInk else colors.ink3,
                style = StrideTextStyles.segmentCount
            )
        }
    }
}

private val CHIP_HEIGHT = 32.dp
