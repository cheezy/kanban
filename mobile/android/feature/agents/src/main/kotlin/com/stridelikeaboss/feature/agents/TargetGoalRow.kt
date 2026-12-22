package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.StrideProgressBar
import com.stridelikeaboss.core.designsystem.component.TonePill
import com.stridelikeaboss.core.designsystem.component.progressFraction
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The board's member goal `.li`, full bleed and one button: the identifier,
 * the title and the pill or fraction, the bar, then what waits and the board.
 * TalkBack takes the counts from the bar, so it reads no fraction.
 */
@Composable
internal fun TargetGoalRow(goal: TargetGoalContent, onOpen: (TargetGoalContent) -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .bleed(LIST_PADDING)
            .clickable(role = Role.Button) { onOpen(goal) }
            .testTag(TargetTags.GOAL)
            .heightIn(min = 56.dp)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(7.dp)
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(text = goal.identifier, color = StrideTheme.colors.ink3, style = StrideTextStyles.code)
            StackingRow(Modifier.weight(1f)) {
                Text(
                    text = goal.title,
                    color = MaterialTheme.colorScheme.onSurface,
                    style = StrideTextStyles.targetName.wrapping()
                )
                PillOrFraction(goal)
            }
        }
        StrideProgressBar(goal.progress, Modifier.fillMaxWidth())
        GoalMeta(goal)
    }
}

@Composable
private fun PillOrFraction(goal: TargetGoalContent) {
    goal.pill?.let { pill -> TonePill(text = stringResource(pill.label), tone = pill.tone) }
    goal.fraction?.let { fraction ->
        Text(
            text = progressFraction(agentsString(fraction), StrideTheme.colors.ink3),
            color = MaterialTheme.colorScheme.onSurface,
            style = StrideTextStyles.targetName.copy(fontFeatureSettings = TABULAR),
            modifier = Modifier.clearAndSetSemantics {}
        )
    }
}

/** The note with the board at the row's end, or the board alone. */
@Composable
private fun GoalMeta(goal: TargetGoalContent) {
    val ink = StrideTheme.colors.ink3
    val style = StrideTextStyles.targetMeta.wrapping()
    val note = goal.note
    if (note == null) {
        Text(goal.board, Modifier.fillMaxWidth(), color = ink, style = style, textAlign = TextAlign.End)
        return
    }
    val reading = goal.noteReading?.let { text -> agentsString(text) }
    StackingRow {
        Text(
            text = agentsString(note),
            color = ink,
            style = style,
            modifier = Modifier.clearAndSetSemantics { reading?.let { words -> contentDescription = words } }
        )
        Text(text = goal.board, color = ink, style = style)
    }
}
