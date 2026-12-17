package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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

private val GOAL_CARD_BORDER = 1.dp

/**
 * The board's `.goalcard` (W3039): Goal, the identifier and the done of total
 * on the first line and the title under it, in violet ink on the violet wash.
 * It opens nothing, and TalkBack reads it as one element.
 */
@Composable
internal fun BoardGoalCard(goal: BoardGoalContent) {
    val colors = StrideTheme.colors
    val shape = RoundedCornerShape(StrideRadius.md)
    val reading = boardsString(goal.reading)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.strideVioletSoft, shape)
            .border(GOAL_CARD_BORDER, colors.strideViolet, shape)
            .clearAndSetSemantics {
                contentDescription = reading
                testTag = BoardsTags.GOAL_CARD
            }
            // The board's .goalcard is border-box: its padding starts inside the border.
            .padding(GOAL_CARD_BORDER)
            .padding(start = 12.dp, top = 8.dp, end = 10.dp, bottom = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        GoalTopRow(goal, colors.strideVioletInk)
        Text(goal.title, color = colors.strideVioletInk, style = StrideTextStyles.goalTitle.wrapping())
    }
}

/** "GOAL G512" with "1/4" at the far end, or under it at the largest font scale, as iOS's `BoardGoalCardTopRow`. */
@Composable
private fun GoalTopRow(goal: BoardGoalContent, ink: Color) {
    val label = stringResource(DesignR.string.goal_title).uppercase(currentLocale())
    val fraction = boardsString(goal.fraction)
    if (GoalCardLayout.stacks(LocalDensity.current.fontScale)) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(label, Modifier.alignByBaseline(), color = ink, style = StrideTextStyles.label)
                Text(goal.identifier, Modifier.alignByBaseline(), color = ink, style = StrideTextStyles.goalCode)
            }
            Text(fraction, color = ink, style = StrideTextStyles.goalCode)
        }
    } else {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(label, Modifier.alignByBaseline(), color = ink, style = StrideTextStyles.label)
            Text(goal.identifier, Modifier.alignByBaseline(), color = ink, style = StrideTextStyles.goalCode)
            Spacer(Modifier.weight(1f))
            Text(fraction, Modifier.alignByBaseline(), color = ink, style = StrideTextStyles.goalCode)
        }
    }
}
