package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.data.GoalsFilter
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import com.stridelikeaboss.core.designsystem.component.wrapping

/** What the Goals side sends back: a filter chosen, a goal opened, Show more. */
@Immutable
internal data class GoalsActions(
    val onSelect: (GoalsFilter) -> Unit = {},
    val onOpen: (ListedGoalContent) -> Unit = {},
    val onShowMore: () -> Unit = {}
)

/**
 * The Goals side below the switch, as the AndroidGoals board draws it: the
 * filter bar, which stays whatever the filter holds, then what
 * [GoalsUiState.content] decides. Its rows touch, so the list adds no gap here.
 */
internal fun LazyListScope.goalsSide(state: GoalsUiState, actions: GoalsActions) {
    item(key = "goals-filters") {
        GoalsFilterBar(state.chips, actions.onSelect, Modifier.padding(top = UNDER_SWITCH, bottom = GOALS_GAP))
    }
    when (state.content) {
        GoalsContent.LOADING -> item(key = "goals-loading") {
            DetailSkeleton(stringResource(DesignR.string.goals_loading), List(SKELETON_ROWS) { SKELETON_HEIGHT })
        }

        GoalsContent.NOTHING_SAVED -> item(key = "goals-nothing") {
            OfflineNotice(
                stringResource(DesignR.string.now_offline_nothing),
                Modifier.testTag(AgentsTags.GOALS_NOTHING_SAVED)
            )
        }

        GoalsContent.EMPTY -> item(key = "goals-empty") { GoalsEmpty() }

        GoalsContent.LIST -> {
            items(state.rows, key = { row -> row.id }) { row -> ListedGoalRow(row, actions.onOpen) }
            if (state.showsMore) {
                item(key = "goals-more") {
                    TextButton(
                        onClick = actions.onShowMore,
                        enabled = state.canShowMore,
                        modifier = Modifier.fillMaxWidth().testTag(AgentsTags.GOALS_MORE)
                    ) {
                        Text(
                            stringResource(DesignR.string.boards_show_more),
                            style = MaterialTheme.typography.labelLarge.wrapping()
                        )
                    }
                }
            }
        }
    }
}

/**
 * The board's "Filter goals" group: Open, Done and No target with their
 * counts, on as many lines as the labels need. A radio button's role has
 * TalkBack say Selected or Not selected, so the colour is never the only sign.
 */
@Composable
private fun GoalsFilterBar(chips: List<GoalsFilterChip>, onSelect: (GoalsFilter) -> Unit, modifier: Modifier) {
    val label = stringResource(DesignR.string.goals_filter_label)
    // A chip lays out at the board's 32 dp; Compose still gives each 48 dp of touch area.
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
        FlowRow(
            modifier = modifier
                .fillMaxWidth()
                .selectableGroup()
                .semantics { contentDescription = label }
                .testTag(AgentsTags.GOALS_FILTERS),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(CHIP_LINES)
        ) {
            for (chip in chips) {
                SegmentChip(
                    label = chip.label,
                    count = chip.count,
                    selected = chip.selected,
                    role = Role.RadioButton,
                    onClick = { onSelect(chip.filter) },
                    wraps = true
                )
            }
        }
    }
}

/** No goal matches the filter: the board's `.li.meta`. */
@Composable
private fun GoalsEmpty() {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .bleed(LIST_PADDING)
            .testTag(AgentsTags.GOALS_EMPTY)
            .heightIn(min = 56.dp)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        contentAlignment = Alignment.CenterStart
    ) {
        Text(
            text = stringResource(DesignR.string.goals_empty),
            color = StrideTheme.colors.ink3,
            style = StrideTextStyles.footnote.wrapping()
        )
    }
}

/** The board's gap between the Goals side's parts, which its items carry themselves. */
internal val GOALS_GAP = 10.dp

/** Between lines of 32 dp chips, so the 48 dp touch areas of one line end where the next line's begin. */
private val CHIP_LINES = 16.dp

/** What the 14 dp under the switch lacks of [CHIP_LINES]: without it the emulator measured the switch's targets as 46. */
private val UNDER_SWITCH = 2.dp
private val SKELETON_HEIGHT = 72.dp
private const val SKELETON_ROWS = 3
