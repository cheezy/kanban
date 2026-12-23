package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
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
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The board's `nav.seg`: a chip per column with its count, the chosen one in
 * orange, in a row that scrolls sideways when the chips outgrow the screen.
 */
@Composable
internal fun ColumnChips(
    chips: List<ColumnChipContent>,
    onSelect: (BoardColumn) -> Unit,
    modifier: Modifier = Modifier
) {
    // A chip lays out at the board's 32 dp; Compose still gives each 48 dp of touch area.
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
        Row(
            modifier = modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .selectableGroup()
                .testTag(BoardsTags.CHIPS),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            for (chip in chips) {
                ColumnChip(chip, onClick = { onSelect(chip.column) })
            }
        }
    }
}

@Composable
private fun ColumnChip(chip: ColumnChipContent, onClick: () -> Unit) {
    val colors = StrideTheme.colors
    val ink = if (chip.chosen) colors.strideOrangeInk else colors.ink2
    Surface(
        selected = chip.chosen,
        onClick = onClick,
        modifier = Modifier.semantics { role = Role.Tab }.testTag(BoardsTags.CHIP),
        shape = MaterialTheme.shapes.small,
        color = if (chip.chosen) colors.strideOrangeSoft else Color.Transparent,
        contentColor = ink,
        border = if (chip.chosen) null else BorderStroke(1.dp, colors.lineInput)
    ) {
        val label: @Composable () -> Unit = {
            Text(stringResource(chip.label), color = ink, style = StrideTextStyles.segment.wrapping())
            chip.count?.let { count -> ChipCount(count, chip.chosen) }
        }
        val padded = Modifier.defaultMinSize(minHeight = CHIP_HEIGHT).padding(horizontal = 12.dp)
        if (ChipLayout.stacks(LocalDensity.current.fontScale)) {
            Column(padded.padding(vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) { label() }
        } else {
            Row(
                padded,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically
            ) { label() }
        }
    }
}

@Composable
private fun ChipCount(count: Int, chosen: Boolean) {
    val colors = StrideTheme.colors
    val locale = currentLocale()
    val text = remember(count, locale) { ChipLayout.count(count, locale) }
    Text(
        text = text,
        color = if (chosen) colors.strideOrangeInk else colors.ink3,
        style = StrideTextStyles.segmentCount
    )
}

private val CHIP_HEIGHT = 32.dp
