package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * A goal on the decision card's chrome: its identifier and done fraction,
 * its title, a [StrideProgressBar] and the pills for what waits on the
 * person, what is in progress and a failed hook. The fraction is not read,
 * since the bar reads the same counts. Given [onClick], the card opens the
 * goal.
 *
 * Android departs from the Agents and Goals boards' goal row, which puts the
 * identifier, the title and the fraction ("4" in ink, "/9" in ink-3) on one
 * line: here the title has a line of its own, so a long title at 200% keeps
 * the card's whole width, and the fraction is one code-style run in ink-2.
 */
@Composable
public fun GoalCard(content: GoalCardContent, modifier: Modifier = Modifier, onClick: (() -> Unit)? = null) {
    val colors = StrideTheme.colors
    StrideCard(modifier = modifier, onClick = onClick) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = content.identifier,
                color = colors.ink3,
                style = StrideTextStyles.code,
                modifier = Modifier.weight(1f)
            )
            Text(
                text =
                    pluralStringResource(
                        R.plurals.goal_progress_fraction,
                        content.progress.total,
                        content.progress.done,
                        content.progress.total
                    ),
                color = colors.ink2,
                style = StrideTextStyles.code,
                modifier = Modifier.clearAndSetSemantics {}
            )
        }
        Text(
            text = content.title,
            color = MaterialTheme.colorScheme.onSurface,
            style = MaterialTheme.typography.titleSmall.wrapping()
        )
        StrideProgressBar(content.progress)
        val pills = content.pills
        if (pills.isNotEmpty()) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                pills.forEach { pill -> TonePill(text = pillText(pill), tone = pill.tone) }
            }
        }
    }
}

@Composable
private fun pillText(pill: GoalCardPill): String = when (pill) {
    is GoalCardPill.WaitingOnYou -> pluralStringResource(R.plurals.goal_waiting_on_you, pill.count, pill.count)
    is GoalCardPill.InProgress -> pluralStringResource(R.plurals.progress_in_progress, pill.count, pill.count)
    GoalCardPill.HookFailed -> stringResource(R.string.goal_hook_failed)
}
