package com.stridelikeaboss.core.designsystem.component

import android.icu.text.MeasureFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The design's decision card (`.dcard`): why it waits, how many tasks it
 * holds up and for how long, the task, its agent, the reviewer's verdicts and
 * the issue, then what the screen adds for the card's kind in [detail], with
 * the screen's buttons in [actions], laid out in a row 8 dp apart that wraps
 * when they do not fit, as at 200% in German. Given [onClick], the card opens
 * what it stands for.
 */
@Composable
public fun DecisionCard(
    content: DecisionCardContent,
    modifier: Modifier = Modifier,
    onClick: (() -> Unit)? = null,
    detail: (@Composable () -> Unit)? = null,
    actions: (@Composable RowScope.() -> Unit)? = null
) {
    StrideCard(modifier = modifier, onClick = onClick) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FlowRow(
                modifier = Modifier.weight(1f),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
                itemVerticalAlignment = Alignment.CenterVertically
            ) {
                DecisionKindLabel(content.kind)
                content.holdsUpPill?.let { count ->
                    TonePill(
                        text = pluralStringResource(R.plurals.decision_holds_up, count, count),
                        tone = StatusTone.Blocked
                    )
                }
            }
            content.waited?.let { waited -> DecisionAge(waited) }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(text = content.identifier, color = StrideTheme.colors.ink3, style = StrideTextStyles.code)
            content.priority?.let { priority -> PriorityDot(priority) }
        }
        Text(
            text = content.title,
            color = MaterialTheme.colorScheme.onSurface,
            style = MaterialTheme.typography.titleSmall.wrapping()
        )
        content.agent?.let { agent -> DecisionAgentRow(agent) }
        if (content.verdicts.isNotEmpty()) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                content.verdicts.forEach { verdict -> VerdictPill(verdict) }
            }
        }
        content.issue?.let { issue -> DecisionIssue(issue) }
        detail?.invoke()
        actions?.let { buttons ->
            FlowRow(
                modifier = Modifier.padding(top = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                buttons()
            }
        }
    }
}

@Composable
private fun DecisionKindLabel(kind: DecisionKind) {
    val colors = StrideTheme.colors
    Row(
        modifier = Modifier.semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(Modifier.size(textScaled(KIND_DOT)).background(kind.color(colors), CircleShape))
        Text(
            text = stringResource(kind.label).uppercase(currentLocale()),
            color = colors.ink3,
            style = StrideTextStyles.label.wrapping()
        )
    }
}

/** A decision's age, drawn short ("2h") and read in full; [tone] colours a long wait and says so. */
@Composable
internal fun DecisionAge(waited: java.time.Duration, tone: WaitTone = WaitTone.Recent) {
    val locale = currentLocale()
    val spoken = remember(waited, locale) { ElapsedTime.text(waited, locale, MeasureFormat.FormatWidth.WIDE) }
    val shown = remember(waited, locale) { ElapsedTime.text(waited, locale, MeasureFormat.FormatWidth.NARROW) }
    val reading = tone.reading?.let { resource -> stringResource(resource, spoken) } ?: spoken
    Text(
        text = shown,
        color = tone.ink(StrideTheme.colors),
        style = StrideTextStyles.code,
        modifier = Modifier.clearAndSetSemantics { contentDescription = reading }
    )
}

@Composable
internal fun DecisionAgentRow(agent: AgentAvatarContent) {
    Row(
        modifier = Modifier.semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(Modifier.clearAndSetSemantics {}) { AgentAvatar(agent, size = AvatarSize.Small) }
        Text(
            text = agent.name,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodySmall.wrapping()
        )
    }
}

/** The design's `.issue`: a warning sign, which is decoration, beside the issue's text, both at the top. */
@Composable
internal fun DecisionIssue(issue: String) {
    val colors = StrideTheme.colors
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(
            painter = painterResource(R.drawable.ic_warning),
            contentDescription = null,
            tint = colors.stBlocked,
            modifier = Modifier.padding(top = 2.dp).size(textScaled(ISSUE_ICON))
        )
        Text(
            text = issue,
            color = colors.stBlocked,
            style = MaterialTheme.typography.bodySmall.wrapping(),
            modifier = Modifier.weight(1f)
        )
    }
}

private const val KIND_DOT = 7f
private const val ISSUE_ICON = 14f
