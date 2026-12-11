package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The Review queue's card, the board's `.dcard` with no kind line: the task
 * and its age, what it holds up and how large it is, its agent, the first
 * failed note and the reviewer's verdicts. Given [onClick], the card opens
 * the review.
 */
@Composable
public fun ReviewQueueCard(
    content: ReviewQueueCardContent,
    modifier: Modifier = Modifier,
    onClick: (() -> Unit)? = null
) {
    StrideCard(modifier = modifier, onClick = onClick) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(text = content.identifier, color = StrideTheme.colors.ink3, style = StrideTextStyles.code)
            content.priority?.let { priority -> PriorityDot(priority) }
            Spacer(Modifier.weight(1f))
            content.waited?.let { waited -> DecisionAge(waited) }
        }
        Text(
            text = content.title,
            color = MaterialTheme.colorScheme.onSurface,
            style = MaterialTheme.typography.titleSmall.wrapping()
        )
        if (content.showsSizeRow) ReviewSizeRow(content)
        content.agent?.let { agent -> DecisionAgentRow(agent) }
        content.issue?.let { issue -> DecisionIssue(issue) }
        if (content.verdicts.isNotEmpty()) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                content.verdicts.forEach { verdict -> VerdictPill(verdict) }
            }
        }
    }
}

@Composable
private fun ReviewSizeRow(content: ReviewQueueCardContent) {
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
        itemVerticalAlignment = Alignment.CenterVertically
    ) {
        content.holdsUpPill?.let { count ->
            TonePill(text = pluralStringResource(R.plurals.decision_holds_up, count, count), tone = StatusTone.Blocked)
        }
        content.size?.let { size -> TonePill(text = stringResource(size.label), tone = StatusTone.Doing) }
        content.files?.let { files ->
            Text(
                text = pluralStringResource(R.plurals.review_queue_files, files, files),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodySmall.wrapping()
            )
        }
    }
}
