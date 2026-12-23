package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.StrideProgressBar
import com.stridelikeaboss.core.designsystem.component.TonePill
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The Goals board's `.li`, full bleed and one button: the identifier, the
 * title and the pill or fraction, the bar, the note, then the board and the
 * target. TalkBack takes the counts from the bar, so it reads no fraction.
 */
@Composable
internal fun ListedGoalRow(goal: ListedGoalContent, onOpen: (ListedGoalContent) -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .bleed(LIST_PADDING)
            .clickable(role = Role.Button) { onOpen(goal) }
            .testTag(AgentsTags.GOAL_ROW)
            .heightIn(min = 56.dp)
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        GoalHead(goal.identifier, goal.title, goal)
        StrideProgressBar(goal.progress, Modifier.fillMaxWidth())
        goal.note?.let { note -> GoalNote(note, goal.noteReading) }
        BoardAndTarget(goal)
    }
}

/** The identifier, then the title with its pill or fraction beside it or, where the title needs the room, under it. */
@Composable
internal fun GoalHead(identifier: String, title: String, standing: GoalStanding) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(text = identifier, color = StrideTheme.colors.ink3, style = StrideTextStyles.code)
        StackingRow(Modifier.weight(1f), leastShare = TITLE_SHARE) {
            Text(
                text = title,
                color = MaterialTheme.colorScheme.onSurface,
                style = StrideTextStyles.targetName.wrapping()
            )
            standing.pill?.let { pill -> TonePill(text = stringResource(pill.label), tone = pill.tone) }
            standing.fraction?.let { fraction -> FractionText(fraction) }
        }
    }
}

/** A goal's [note], of which TalkBack reads only [reading]: the bar reads the rest. */
@Composable
internal fun GoalNote(note: AgentsText, reading: AgentsText?) {
    val words = reading?.let { text -> agentsString(text) }
    Text(
        text = agentsString(note),
        color = StrideTheme.colors.ink3,
        style = StrideTextStyles.targetMeta.wrapping(),
        modifier = Modifier.clearAndSetSemantics { words?.let { read -> contentDescription = read } }
    )
}

/** The board, the middot TalkBack skips, and the target, which goes to a line of its own when both do not fit. */
@Composable
private fun BoardAndTarget(goal: ListedGoalContent) {
    val colors = StrideTheme.colors
    val style = StrideTextStyles.targetMeta.wrapping()
    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(text = goal.board, color = colors.ink3, style = style)
        Text(text = MIDDOT, color = colors.ink3, style = style, modifier = Modifier.clearAndSetSemantics {})
        Text(text = agentsString(goal.target), color = if (goal.hasTarget) colors.ink3 else colors.ink2, style = style)
    }
}

/** The board's `aria-hidden` separator, the same in every language. */
private const val MIDDOT = "·"

/** Under half the row, a goal's title breaks short words with a hyphen to keep its pill beside it. */
private const val TITLE_SHARE = 0.5f
