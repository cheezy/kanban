package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.OfflineNotice
import com.stridelikeaboss.core.designsystem.component.StatusTile
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The Targets side below the switch, as the AndroidTargets board draws it; [TargetsUiState.content] decides what shows. */
internal fun LazyListScope.targetsSide(state: TargetsUiState, onOpenTarget: (TargetRowContent) -> Unit) {
    when (state.content) {
        TargetsContent.LOADING -> item(key = "targets-loading") { TargetsSkeleton() }

        TargetsContent.NOTHING_SAVED -> item(key = "targets-nothing") {
            OfflineNotice(
                stringResource(DesignR.string.now_offline_nothing),
                Modifier.testTag(AgentsTags.TARGETS_NOTHING_SAVED)
            )
        }

        TargetsContent.EMPTY -> item(key = "targets-empty") { TargetsEmpty() }

        TargetsContent.LIST -> {
            item(key = "targets-heading") { TargetsHeading(state) }
            item(key = "targets-tiles") { TargetTiles(state) }
            item(key = "targets-rows") {
                Column(Modifier.testTag(AgentsTags.TARGET_ROWS)) {
                    state.rows.forEach { row -> TargetRow(row, onOpenTarget) }
                }
            }
            item(key = "targets-footer") { TargetsFooter() }
        }
    }
}

/** The board's `.ucase` "Targets" with the `.meta` at-risk count beside it, read as one heading. */
@Composable
private fun TargetsHeading(state: TargetsUiState) {
    SectionHeading(
        title = stringResource(DesignR.string.agents_side_targets),
        detail = agentsString(state.heading),
        modifier = Modifier.padding(start = 2.dp, top = 4.dp, end = 2.dp)
    )
}

/** The status tiles, in the rows the state gives them for the text's size and the column's width. */
@Composable
private fun TargetTiles(state: TargetsUiState) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val rows = state.tileRows(LocalDensity.current.fontScale, maxWidth.value)
        Column(Modifier.testTag(AgentsTags.TARGET_TILES), verticalArrangement = Arrangement.spacedBy(TILE_GAP)) {
            rows.forEach { tiles ->
                Row(horizontalArrangement = Arrangement.spacedBy(TILE_GAP)) {
                    tiles.forEach { tile -> StatusTile(tile.status, tile.count, Modifier.weight(1f)) }
                }
            }
        }
    }
}

/** The board's `p.foot`: how the status is worked out, and that a pull refreshes it. */
@Composable
private fun TargetsFooter() {
    Text(
        text = stringResource(DesignR.string.targets_footer),
        color = StrideTheme.colors.ink3,
        style = StrideTextStyles.footnote.wrapping(),
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp)
    )
}

/** Sunken rows in the shape of the list, read as one label. */
@Composable
private fun TargetsSkeleton() {
    val label = stringResource(DesignR.string.targets_loading)
    Column(
        modifier = Modifier.clearAndSetSemantics {
            contentDescription = label
            testTag = AgentsTags.TARGETS_LOADING
        },
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        repeat(SKELETON_ROWS) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(SKELETON_HEIGHT)
                    .background(StrideTheme.colors.surfaceSunken, MaterialTheme.shapes.large)
            )
        }
    }
}

/** No target: the board's `.meta` line. */
@Composable
private fun TargetsEmpty() {
    Text(
        text = stringResource(DesignR.string.targets_empty),
        color = StrideTheme.colors.ink3,
        style = StrideTextStyles.footnote.wrapping(),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 2.dp).testTag(AgentsTags.TARGETS_EMPTY)
    )
}

private val TILE_GAP = 6.dp
private val SKELETON_HEIGHT = 72.dp
private const val SKELETON_ROWS = 3
