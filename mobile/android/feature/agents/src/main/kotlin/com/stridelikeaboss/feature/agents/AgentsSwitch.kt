package com.stridelikeaboss.feature.agents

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
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.currentLocale

/**
 * The board's `nav.seg`: Agents, Targets and Goals as chips, the chosen one in
 * orange, in a row that scrolls sideways when the chips outgrow the screen.
 */
@Composable
internal fun AgentsSwitch(chips: List<AgentsSideChip>, onSelect: (AgentsSide) -> Unit, modifier: Modifier = Modifier) {
    // A chip lays out at the board's 32 dp; Compose still gives each 48 dp of touch area.
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
        Row(
            modifier = modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .selectableGroup()
                .testTag(AgentsTags.SWITCH),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            for (chip in chips) {
                SideChip(chip, onClick = { onSelect(chip.side) })
            }
        }
    }
}

@Composable
private fun SideChip(chip: AgentsSideChip, onClick: () -> Unit) {
    val colors = StrideTheme.colors
    val ink = if (chip.selected) colors.strideOrangeInk else colors.ink2
    val locale = currentLocale()
    Surface(
        selected = chip.selected,
        onClick = onClick,
        modifier = Modifier.semantics { role = Role.Tab },
        shape = MaterialTheme.shapes.small,
        color = if (chip.selected) colors.strideOrangeSoft else Color.Transparent,
        contentColor = ink,
        // The chosen chip keeps its border, drawn clear, so its padding stays the board's 12 plus the line.
        border = BorderStroke(LINE, if (chip.selected) Color.Transparent else colors.lineInput)
    ) {
        val label: @Composable () -> Unit = {
            Text(stringResource(chip.side.label), color = ink, style = StrideTextStyles.segment)
            chip.count?.let { count ->
                Text(
                    text = remember(count, locale) { SwitchLayout.count(count, locale) },
                    color = if (chip.selected) colors.strideOrangeInk else colors.ink3,
                    style = StrideTextStyles.segmentCount
                )
            }
        }
        val padded = Modifier.defaultMinSize(minHeight = CHIP_HEIGHT).padding(horizontal = 12.dp + LINE)
        if (SwitchLayout.stacks(LocalDensity.current.fontScale)) {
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

private val CHIP_HEIGHT = 32.dp
private val LINE = 1.dp
