package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * The board's `nav.seg`: Agents, Targets and Goals as chips, the chosen one in
 * orange, in a row that scrolls sideways when the chips outgrow the screen.
 */
@Composable
internal fun AgentsSwitch(chips: List<AgentsSideChip>, onSelect: (AgentsSide) -> Unit, modifier: Modifier = Modifier) {
    val stacks = SwitchLayout.stacks(LocalDensity.current.fontScale)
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
                SegmentChip(
                    label = chip.side.label,
                    count = chip.count,
                    selected = chip.selected,
                    role = Role.Tab,
                    onClick = { onSelect(chip.side) },
                    stacks = stacks
                )
            }
        }
    }
}
