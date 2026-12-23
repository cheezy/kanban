package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.AgentAvatar
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.AvatarSize
import com.stridelikeaboss.core.designsystem.component.StrideCard
import com.stridelikeaboss.core.designsystem.component.StrideProgressBar
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The board's header: where the goal is, its title, who works on it, its progress and its target. */
@Composable
internal fun GoalHeader(goal: GoalDetailContent) {
    val ink = StrideTheme.colors.ink3
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(text = agentsString(goal.place), color = ink, style = StrideTextStyles.code.wrapping())
        Text(
            text = goal.title,
            color = MaterialTheme.colorScheme.onSurface,
            style = StrideTextStyles.title.wrapping(),
            modifier = Modifier.semantics { heading() }
        )
        StackingRow {
            GoalAgents(goal)
            FractionText(goal.fraction)
        }
        StrideProgressBar(goal.progress, Modifier.fillMaxWidth())
        goal.partOf?.let { target ->
            Text(text = agentsString(target), color = ink, style = StrideTextStyles.footnote.wrapping())
        }
    }
}

/** The avatars, which the names beside them say; nothing when no agent worked on the goal. */
@Composable
private fun GoalAgents(goal: GoalDetailContent) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.clearAndSetSemantics {}, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            goal.avatars.forEach { name -> AgentAvatar(AgentAvatarContent(name), size = AvatarSize.Small) }
        }
        goal.agents?.let { names ->
            Text(
                text = agentsString(names),
                color = StrideTheme.colors.ink3,
                style = StrideTextStyles.footnote.wrapping()
            )
        }
    }
}

/** One column: its dot, name and count, then its tasks or that it has none, and Done's archived line. */
@Composable
internal fun GoalGroup(group: GoalGroupContent, onOpen: (GoalRowContent) -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(
            modifier = Modifier.padding(start = 2.dp, top = 4.dp, end = 2.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(Modifier.size(textScaled(DOT)).background(group.tone.ink(StrideTheme.colors), CircleShape))
            SectionHeading(title = stringResource(group.label), detail = agentsString(group.count))
        }
        group.empty?.let { empty ->
            StrideCard {
                Text(
                    text = agentsString(empty),
                    color = StrideTheme.colors.ink2,
                    style = MaterialTheme.typography.bodyMedium.wrapping()
                )
            }
        }
        // An empty column would still take the spacing.
        if (group.rows.isNotEmpty()) {
            Column { group.rows.forEach { row -> GoalTaskRow(row, onOpen) } }
        }
        group.archived?.let { archived ->
            Text(
                text = agentsString(archived),
                color = StrideTheme.colors.ink3,
                style = StrideTextStyles.targetMeta.wrapping(),
                modifier = Modifier.padding(horizontal = 2.dp)
            )
        }
    }
}

/**
 * The board's task `.li`, full bleed and one button: the identifier with the
 * time in the column at the row's end, the title, and who works on it.
 */
@Composable
private fun GoalTaskRow(row: GoalRowContent, onOpen: (GoalRowContent) -> Unit) {
    val ink = StrideTheme.colors.ink3
    val reading = agentsString(row.ageReading)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .bleed(LIST_PADDING)
            .clickable(role = Role.Button) { onOpen(row) }
            .testTag(GoalTags.TASK)
            .heightIn(min = 56.dp)
            .padding(horizontal = 14.dp, vertical = 9.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        StackingRow {
            Text(text = row.identifier, color = ink, style = StrideTextStyles.code.wrapping())
            Text(
                text = agentsString(row.age),
                color = ink,
                style = StrideTextStyles.rowNote.wrapping(),
                modifier = Modifier.clearAndSetSemantics { contentDescription = reading }
            )
        }
        Text(
            text = row.title,
            color = MaterialTheme.colorScheme.onSurface,
            style = StrideTextStyles.goalTaskTitle.wrapping()
        )
        row.agent?.let { agent -> TaskAgent(agent) }
    }
}

@Composable
private fun TaskAgent(name: String) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.clearAndSetSemantics {}) {
            AgentAvatar(AgentAvatarContent(name), size = AvatarSize.Small)
        }
        Text(text = name, color = StrideTheme.colors.ink3, style = StrideTextStyles.targetMeta.wrapping())
    }
}

private const val DOT = 7f
