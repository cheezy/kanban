package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The tablet Review queue's row, the board's `.rq`: the task and its age, its
 * title, then its verdicts by their short names (one "All 4" pill when the
 * content gives [ReviewQueueCardContent.allPassed]), its file count, what it
 * holds up and where a large change may be approved, above a line. Given
 * [onClick], the row opens the review; the [selected] one, the board's
 * `.rq.on`, is an orange-soft card with no line, set in from the edges.
 */
@Composable
public fun ReviewQueueRow(
    content: ReviewQueueCardContent,
    modifier: Modifier = Modifier,
    selected: Boolean = false,
    onClick: (() -> Unit)? = null
) {
    val line = if (selected) Color.Transparent else MaterialTheme.colorScheme.outlineVariant
    Column(
        modifier =
            modifier
                .fillMaxWidth()
                .then(if (selected) Modifier.selectedCard() else Modifier)
                .then(if (onClick == null) Modifier else Modifier.clickable(onClick = onClick))
                .semantics(mergeDescendants = true) { if (selected) this.selected = true }
                .drawBehind {
                    val y = size.height - ROW_LINE.toPx() / 2
                    drawLine(line, Offset(0f, y), Offset(size.width, y), ROW_LINE.toPx())
                }.padding(start = 16.dp, top = 12.dp, end = 16.dp, bottom = 12.dp + ROW_LINE),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(text = content.identifier, color = StrideTheme.colors.ink3, style = StrideTextStyles.code)
            content.priority?.let { priority -> PriorityDot(priority) }
            Spacer(Modifier.weight(1f))
            content.waited?.let { waited -> DecisionAge(waited, content.waitTone) }
        }
        Text(
            text = content.title,
            color = MaterialTheme.colorScheme.onSurface,
            style = (if (selected) StrideTextStyles.noticeTitle else StrideTextStyles.queueRowTitle).wrapping()
        )
        content.agent?.let { agent -> DecisionAgentRow(agent) }
        content.issue?.let { issue -> DecisionIssue(issue) }
        RowPills(content)
    }
}

/** The `.rq.on` of the Android boards: `margin: 4px 8px`, the 16 dp corner and orange-soft. */
@Composable
private fun Modifier.selectedCard(): Modifier = padding(horizontal = 8.dp, vertical = 4.dp)
    .clip(MaterialTheme.shapes.large)
    .background(MaterialTheme.colorScheme.primaryContainer)

@Composable
private fun RowPills(content: ReviewQueueCardContent) {
    FlowRow(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
        itemVerticalAlignment = Alignment.CenterVertically
    ) {
        val allPassed = content.allPassed
        if (allPassed != null) {
            AllPassedPill(allPassed)
        } else {
            content.verdicts.forEach { verdict ->
                VerdictPill(verdict, text = stringResource(verdict.section.short))
            }
        }
        content.files?.let { files -> FileChip(pluralStringResource(R.plurals.review_queue_files, files, files)) }
        Spacer(Modifier.weight(1f))
        content.holdsUpPill?.let { count ->
            TonePill(text = pluralStringResource(R.plurals.decision_holds_up, count, count), tone = StatusTone.Blocked)
        }
        content.size?.note?.let { note ->
            Text(
                text = stringResource(note),
                color = StrideTheme.colors.ink3,
                style = StrideTextStyles.rowNote.wrapping()
            )
        }
    }
}

/** The design's `.chip`: ink-2 text in a capsule with a line border. */
@Composable
private fun FileChip(text: String) {
    Box(
        modifier =
            Modifier
                .heightIn(min = textScaled(CHIP_HEIGHT))
                .border(ROW_LINE, MaterialTheme.colorScheme.outlineVariant, CircleShape)
                .padding(horizontal = 7.dp + ROW_LINE),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = text,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            style = StrideTextStyles.chip.wrapping()
        )
    }
}

private val ROW_LINE = 1.dp

private const val CHIP_HEIGHT = 20f
