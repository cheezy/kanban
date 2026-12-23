package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The board's `.goalrow` (W3040): on a Backlog the person may change, the
 * goal's own check beside its card, outside the card's single TalkBack element.
 */
@Composable
internal fun BoardGoalRow(goal: BoardGoalContent, onToggle: () -> Unit) {
    val check = goal.check ?: return BoardGoalCard(goal, picked = false)
    Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        val spec = BoardCheckSpec(
            picked = check.picked,
            enabled = check.enabled,
            label = boardsString(goal.checkLabel),
            state = null,
            hint = boardsString(goal.checkHint),
            onToggle = onToggle
        )
        // The board's 24 by 40 slot holds the box 10 dp down; the target grows to 48 dp around it.
        BoardCheck(
            spec,
            BoardsTags.GOAL_CHECK,
            Modifier.size(width = 24.dp, height = 40.dp).requiredSize(CHECK_TARGET),
            Alignment.TopCenter,
            squareInset = 14.dp
        )
        BoardGoalCard(goal, picked = check.picked, modifier = Modifier.weight(1f))
    }
}

/**
 * The board's `.goalcard` (W3039): Goal, the identifier and the done of total
 * on the first line and the title under it, in violet ink on the violet wash,
 * with an orange edge while its check is on. It opens nothing, and TalkBack
 * reads it as one element.
 */
@Composable
internal fun BoardGoalCard(goal: BoardGoalContent, picked: Boolean, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    val shape = RoundedCornerShape(StrideRadius.md)
    val reading = boardsString(goal.reading)
    val edge = if (picked) PICKED_BORDER else GOAL_CARD_BORDER
    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(colors.strideVioletSoft, shape)
            // lesson-ok: the padding below holds the 1 dp border; the picked 2 dp edge is the board's box-shadow ring
            .border(edge, picked.edgeColor(colors.strideViolet, colors.strideOrangeInk), shape)
            .clearAndSetSemantics {
                contentDescription = reading
                testTag = BoardsTags.GOAL_CARD
            }
            .padding(GOAL_CARD_BORDER)
            .padding(start = 12.dp, top = 8.dp, end = 10.dp, bottom = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        GoalTopRow(goal, colors.strideVioletInk)
        Text(goal.title, color = colors.strideVioletInk, style = StrideTextStyles.goalTitle.wrapping())
    }
}

private fun Boolean.edgeColor(line: Color, picked: Color): Color = if (this) picked else line

private val GOAL_CARD_BORDER = 1.dp
private val PICKED_BORDER = 2.dp
private val CHECK_TARGET = 48.dp

/** "GOAL G512" with "1/4" at the far end, or under it at the largest font scale, as iOS's `BoardGoalCardTopRow`. */
@Composable
private fun GoalTopRow(goal: BoardGoalContent, ink: Color) {
    val label = stringResource(DesignR.string.goal_title).uppercase(currentLocale())
    val fraction = boardsString(goal.fraction)
    if (GoalCardLayout.stacks(LocalDensity.current.fontScale)) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(label, Modifier.alignByBaseline(), color = ink, style = StrideTextStyles.label.wrapping())
                Text(goal.identifier, Modifier.alignByBaseline(), color = ink, style = StrideTextStyles.goalCode)
            }
            Text(fraction, color = ink, style = StrideTextStyles.goalCode)
        }
    } else {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(label, Modifier.alignByBaseline(), color = ink, style = StrideTextStyles.label.wrapping())
            Text(goal.identifier, Modifier.alignByBaseline(), color = ink, style = StrideTextStyles.goalCode)
            Spacer(Modifier.weight(1f))
            Text(fraction, Modifier.alignByBaseline(), color = ink, style = StrideTextStyles.goalCode)
        }
    }
}
