package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.SECTION_PADDING
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.StrideCard
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import com.stridelikeaboss.core.designsystem.component.StrideProgressBar
import com.stridelikeaboss.core.designsystem.component.TonePill
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The board's header: the name, then the pills and the dates, which wrap under them when they do not fit beside. */
@Composable
internal fun TargetHeader(header: TargetRowContent) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(
            text = header.name,
            color = MaterialTheme.colorScheme.onSurface,
            style = StrideTextStyles.title.wrapping(),
            modifier = Modifier.semantics { heading() }
        )
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
            itemVerticalAlignment = Alignment.CenterVertically
        ) {
            Pills(header.pills)
            Text(
                text = agentsString(header.dates),
                color = StrideTheme.colors.ink3,
                style = StrideTextStyles.footnote.wrapping()
            )
        }
    }
}

/** The board's `.notice`: why the target is at risk, in the server's reasons. */
@Composable
internal fun TargetRiskBox(risk: TargetRiskContent) {
    StrideNotice(
        title = stringResource(DesignR.string.target_risk_heading),
        icon = R.drawable.ic_target_risk,
        tone = StatusTone.Doing,
        modifier = Modifier.testTag(TargetTags.RISK)
    ) {
        risk.slip?.let { slip -> NoticeText(agentsString(slip)) }
        risk.stalled.forEach { goal -> StalledGoalLines(goal) }
    }
}

/** "G512 · Organization seats" over the agents that stall it, read by TalkBack as one. */
@Composable
private fun StalledGoalLines(goal: StalledGoalContent) {
    Column(
        modifier = Modifier.semantics(mergeDescendants = true) {}.testTag(TargetTags.STALLED),
        verticalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        Text(
            text = agentsString(goal.title),
            color = MaterialTheme.colorScheme.onSurface,
            style = StrideTextStyles.buttonSmall.wrapping()
        )
        goal.agents.forEach { agent ->
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
                itemVerticalAlignment = Alignment.CenterVertically
            ) {
                NoticeText(agent.name)
                Pills(agent.pills)
            }
        }
    }
}

@Composable
private fun NoticeText(text: String) {
    Text(
        text = text,
        color = MaterialTheme.colorScheme.onSurface,
        style = MaterialTheme.typography.bodyMedium.wrapping()
    )
}

@Composable
private fun Pills(pills: List<TargetPill>) {
    pills.forEach { pill -> TonePill(text = stringResource(pill.label), tone = pill.tone) }
}

/** The board's `.section`: the bar, unread since Work done says the same, over the `.kv` rows. */
@Composable
internal fun TargetProgress(target: TargetDetailContent) {
    StrideCard(contentPadding = SECTION_PADDING, spacing = 10.dp) {
        Box(Modifier.clearAndSetSemantics {}) {
            StrideProgressBar(target.header.progress, Modifier.fillMaxWidth())
        }
        Column {
            ValueRow(stringResource(DesignR.string.target_work_done)) {
                Text(
                    text = agentsString(target.workDone),
                    color = MaterialTheme.colorScheme.onSurface,
                    style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = TABULAR).wrapping()
                )
            }
            target.estimatedFinish?.let { finish ->
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                ValueRow(stringResource(DesignR.string.target_estimated_finish)) { EstimatedFinishText(finish) }
            }
        }
    }
}

/** The estimate: in the at-risk ink at 600 when the server says it slipped. */
@Composable
private fun EstimatedFinishText(finish: EstimatedFinish) {
    val slipped = finish.slipped
    val style = if (slipped) StrideTextStyles.noticeTitle else MaterialTheme.typography.bodyMedium
    Text(
        text = agentsString(finish.day),
        color = if (slipped) StrideTheme.colors.stDoing else MaterialTheme.colorScheme.onSurface,
        style = style.copy(fontFeatureSettings = TABULAR).wrapping()
    )
}

/** The board's `.kv`: a label and its value, read as one, the value under the label when both do not fit. */
@Composable
private fun ValueRow(label: String, value: @Composable () -> Unit) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 36.dp)
            // Under the row's height at the default text size; clears the line above at the largest.
            .padding(vertical = 4.dp)
            .semantics(mergeDescendants = true) {}
            .testTag(TargetTags.VALUE),
        contentAlignment = Alignment.CenterStart
    ) {
        StackingRow {
            Text(
                text = label,
                color = StrideTheme.colors.ink2,
                style = MaterialTheme.typography.bodyMedium.wrapping()
            )
            value()
        }
    }
}

/** The board's `.ucase` Goals with "2 of 4 done" beside it. */
@Composable
internal fun TargetGoalsHeading(summary: AgentsText?) {
    SectionHeading(
        title = stringResource(DesignR.string.target_goals),
        detail = summary?.let { text -> agentsString(text) },
        modifier = Modifier.padding(start = 2.dp, top = 6.dp, end = 2.dp)
    )
}

/** The member goals, or that there is none yet. */
@Composable
internal fun TargetGoals(goals: List<TargetGoalContent>, onOpen: (TargetGoalContent) -> Unit) {
    if (goals.isEmpty()) {
        Text(
            text = stringResource(DesignR.string.target_no_goals),
            color = StrideTheme.colors.ink3,
            style = StrideTextStyles.footnote.wrapping(),
            modifier = Modifier.padding(horizontal = 2.dp)
        )
    } else {
        Column { goals.forEach { goal -> TargetGoalRow(goal, onOpen) } }
    }
}

/** The board's `p.foot`: what only the web does. */
@Composable
internal fun TargetFooter() {
    Text(
        text = stringResource(DesignR.string.target_footer),
        color = StrideTheme.colors.ink3,
        style = StrideTextStyles.footnote.wrapping(),
        modifier = Modifier.padding(horizontal = 4.dp)
    )
}

/** The board's not-found state: the lock, the sentence and Show Goals. */
@Composable
internal fun TargetNotFound(onShowGoals: () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        Icon(
            painterResource(R.drawable.ic_target_gone),
            contentDescription = null,
            tint = StrideTheme.colors.ink3,
            modifier = Modifier.size(textScaled(LOCK))
        )
        Text(
            text = stringResource(DesignR.string.target_not_found),
            color = StrideTheme.colors.ink2,
            style = StrideTextStyles.body.wrapping(),
            textAlign = TextAlign.Center
        )
        OutlinedButton(
            onClick = onShowGoals,
            shape = CircleShape,
            colors = ButtonDefaults.outlinedButtonColors(
                containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
                contentColor = MaterialTheme.colorScheme.onSurface
            ),
            border = BorderStroke(BUTTON_LINE, MaterialTheme.colorScheme.outline),
            contentPadding = PaddingValues(horizontal = 20.dp + BUTTON_LINE),
            modifier = Modifier.heightIn(min = 48.dp)
        ) {
            Text(
                text = stringResource(DesignR.string.target_show_goals),
                style = MaterialTheme.typography.labelLarge.wrapping(),
                textAlign = TextAlign.Center
            )
        }
    }
}

private const val LOCK = 32f
private val BUTTON_LINE = 1.dp
