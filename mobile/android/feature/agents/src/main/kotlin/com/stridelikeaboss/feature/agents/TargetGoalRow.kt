package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.StrideProgressBar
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
        GoalHead(goal.identifier, goal.title, goal)
        StrideProgressBar(goal.progress, Modifier.fillMaxWidth())
        GoalMeta(goal)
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
    StackingRow {
        GoalNote(note, goal.noteReading)
        Text(text = goal.board, color = ink, style = style)
    }
}
