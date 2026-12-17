package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.PriorityDot
import com.stridelikeaboss.core.designsystem.component.SECTION_PADDING
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.StrideCard
import com.stridelikeaboss.core.designsystem.component.StrideNotice
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.dashedBorder
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.util.TimeZone

/** One of the task's items under the list's banners: the header, a notice or a card. */
@Composable
internal fun TaskSection(
    item: TaskItem,
    task: TaskContent,
    state: TaskDetailUiState,
    onOpenOnWeb: () -> Unit,
    timeZone: TimeZone
) {
    when (item) {
        TaskItem.HEADER -> TaskHeader(task)

        TaskItem.DECIDED -> StrideNotice(
            text = stringResource(DesignR.string.review_already_decided),
            icon = R.drawable.ic_task_decided,
            tone = StatusTone.Review,
            modifier = Modifier.testTag(TaskTags.DECIDED)
        )

        TaskItem.ARCHIVED -> StrideNotice(
            text = stringResource(DesignR.string.task_archived),
            icon = R.drawable.ic_task_archived,
            tone = StatusTone.Doing,
            modifier = Modifier.testTag(TaskTags.ARCHIVED)
        )

        TaskItem.DESCRIPTION -> TaskCard(stringResource(DesignR.string.task_description)) {
            EmptyOr(task.description, DesignR.string.task_no_description) { text -> BodyText(text) }
        }

        TaskItem.CRITERIA -> TaskCard(stringResource(DesignR.string.task_criteria)) {
            TextList(task.criteria, DesignR.string.task_no_criteria)
        }

        TaskItem.KEY_FILES -> KeyFilesCard(task.keyFiles)

        TaskItem.SECURITY -> TaskCard(stringResource(DesignR.string.task_security)) {
            TextList(task.securityNotes, DesignR.string.task_no_security)
        }

        TaskItem.COMMENTS -> CommentsCard(task, state, onOpenOnWeb, timeZone)

        else -> Unit
    }
}

/** The identifier, the priority and the column, then the title. */
@Composable
private fun TaskHeader(task: TaskContent) {
    val colors = StrideTheme.colors
    Column(
        modifier = Modifier.fillMaxWidth().padding(start = 2.dp, top = 4.dp, end = 2.dp, bottom = 2.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
            itemVerticalAlignment = Alignment.CenterVertically
        ) {
            Text(text = task.identifier, style = StrideTextStyles.code, color = colors.ink3)
            task.priority?.let { priority -> PriorityDot(priority) }
            Text(text = task.column, style = StrideTextStyles.footnote.wrapping(), color = colors.ink3)
        }
        Text(
            text = task.title,
            style = StrideTextStyles.title.wrapping(),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.semantics { heading() }.testTag(TaskTags.TITLE)
        )
    }
}

/** A `.section` card under its upper-case label. */
@Composable
private fun TaskCard(
    label: String,
    modifier: Modifier = Modifier,
    spacing: Dp = 8.dp,
    content: @Composable () -> Unit
) {
    StrideCard(modifier = modifier, contentPadding = SECTION_PADDING, spacing = spacing) {
        SectionLabel(label)
        content()
    }
}

@Composable
private fun SectionLabel(text: String, modifier: Modifier = Modifier) {
    Text(
        text = text.uppercase(currentLocale()),
        style = StrideTextStyles.label.wrapping(),
        color = StrideTheme.colors.ink3,
        modifier = modifier.semantics { heading() }
    )
}

/** The text when there is some, else the section's empty line. */
@Composable
private fun <T> EmptyOr(value: T?, empty: Int, content: @Composable (T) -> Unit) {
    value?.let { shown -> content(shown) } ?: EmptyLine(empty)
}

@Composable
private fun EmptyLine(text: Int) {
    Text(
        text = stringResource(text),
        style = StrideTextStyles.cardBody.wrapping(),
        color = StrideTheme.colors.ink2
    )
}

@Composable
private fun BodyText(text: String) {
    Text(text = text, style = StrideTextStyles.cardBody.wrapping(), color = StrideTheme.colors.ink2)
}

/** The board's `.tlist`: a bullet in its own column beside each line. */
@Composable
private fun TextList(lines: List<String>, empty: Int) {
    EmptyOr(lines.takeIf(List<String>::isNotEmpty), empty) { shown ->
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (line in shown) {
                Row {
                    Text(
                        text = BULLET,
                        style = StrideTextStyles.cardBody,
                        color = StrideTheme.colors.ink2,
                        modifier = Modifier.width(BULLET_COLUMN)
                    )
                    BodyText(line)
                }
            }
        }
    }
}

/** Each file's path, and its note under it when it has one, with a rule between files. */
@Composable
private fun KeyFilesCard(files: List<TaskKeyFileRow>) {
    TaskCard(stringResource(DesignR.string.task_key_files), spacing = 2.dp) {
        EmptyOr(files.takeIf(List<TaskKeyFileRow>::isNotEmpty), DesignR.string.task_no_key_files) { shown ->
            Column(Modifier.padding(top = 4.dp)) {
                shown.forEachIndexed { index, file ->
                    if (index > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    Column(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
                        verticalArrangement = Arrangement.spacedBy(2.dp)
                    ) {
                        Text(
                            text = file.path,
                            style = StrideTextStyles.detailMono,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        file.note?.let { note ->
                            Text(
                                text = note,
                                style = StrideTextStyles.footnote.wrapping(),
                                color = StrideTheme.colors.ink2
                            )
                        }
                    }
                }
            }
        }
    }
}

/** Older comments are on the web when there are some, then the last comments, oldest first. */
@Composable
private fun CommentsCard(task: TaskContent, state: TaskDetailUiState, onOpenOnWeb: () -> Unit, timeZone: TimeZone) {
    val ring = if (state.ringsComments) Modifier.ring().testTag(TaskTags.COMMENTS_RING) else Modifier
    Box(Modifier.testTag(TaskTags.COMMENTS)) {
        CommentsCardBody(task, state, onOpenOnWeb, timeZone, ring)
    }
}

@Composable
private fun CommentsCardBody(
    task: TaskContent,
    state: TaskDetailUiState,
    onOpenOnWeb: () -> Unit,
    timeZone: TimeZone,
    ring: Modifier
) {
    TaskCard(stringResource(DesignR.string.task_comments), modifier = ring, spacing = 12.dp) {
        if (task.hasMoreComments) {
            TaskWebButton(
                text = stringResource(DesignR.string.task_older_comments),
                enabled = state.canOpenOnWeb,
                onClick = onOpenOnWeb,
                modifier = Modifier.fillMaxWidth().testTag(TaskTags.OLDER_COMMENTS)
            )
        }
        EmptyOr(task.comments.takeIf(List<TaskCommentRow>::isNotEmpty), DesignR.string.task_no_comments) { shown ->
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                shown.forEachIndexed { index, comment ->
                    if (index > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    Comment(comment, timeZone)
                }
            }
        }
    }
}

@Composable
private fun Comment(comment: TaskCommentRow, timeZone: TimeZone) {
    val locale = currentLocale()
    val postedAt = remember(comment, locale, timeZone) {
        val zone = timeZone.toZoneId()
        comment.postedDate(locale, zone) to comment.postedTime(locale, zone)
    }
    val posted = stringResource(DesignR.string.task_comment_posted, postedAt.first, postedAt.second)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            itemVerticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = comment.author,
                style = StrideTextStyles.noticeTitle.wrapping(),
                color = MaterialTheme.colorScheme.onSurface
            )
            Text(text = posted, style = StrideTextStyles.footnote.wrapping(), color = StrideTheme.colors.ink2)
        }
        BodyText(comment.content)
    }
}

/** The task is no longer on the person's boards: the folder, the sentence and Open on the web. */
@Composable
internal fun TaskGone(canOpenOnWeb: Boolean, onOpenOnWeb: () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 24.dp, top = 72.dp, end = 24.dp)
            .testTag(TaskTags.GONE),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        Icon(
            painterResource(R.drawable.ic_task_gone),
            contentDescription = null,
            tint = StrideTheme.colors.ink3,
            modifier = Modifier.size(textScaled(GONE_ICON))
        )
        Text(
            text = stringResource(DesignR.string.task_gone),
            style = StrideTextStyles.body.wrapping(),
            color = StrideTheme.colors.ink2,
            textAlign = TextAlign.Center
        )
        TaskWebButton(
            text = stringResource(DesignR.string.now_open_on_web),
            enabled = canOpenOnWeb,
            onClick = onOpenOnWeb,
            modifier = Modifier.fillMaxWidth().testTag(TaskTags.OPEN_ON_WEB)
        )
    }
}

/** The board's `.btn` with the external-link icon, which opens the task on the web. */
@Composable
private fun TaskWebButton(text: String, enabled: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val hint = stringResource(DesignR.string.task_open_on_web_hint)
    val touchArea = if (enabled) LocalMinimumInteractiveComponentSize.current else Dp.Unspecified
    val edge = StrideTheme.colors.lineInput
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides touchArea) {
        OutlinedButton(
            onClick = onClick,
            enabled = enabled,
            shape = CircleShape,
            colors = ButtonDefaults.outlinedButtonColors(
                containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
                contentColor = MaterialTheme.colorScheme.onSurface,
                disabledContainerColor = StrideTheme.colors.surfaceSunken,
                disabledContentColor = StrideTheme.colors.ink3
            ),
            border = if (enabled) BorderStroke(1.dp, MaterialTheme.colorScheme.outline) else null,
            contentPadding = BUTTON_PADDING,
            modifier = modifier
                .semantics {
                    if (enabled) {
                        onClick(label = hint) {
                            onClick()
                            true
                        }
                    }
                }
                .heightIn(min = BUTTON_HEIGHT)
                .then(if (enabled) Modifier else Modifier.dashedBorder(edge, BUTTON_HEIGHT / 2))
        ) {
            Icon(
                painterResource(R.drawable.ic_task_external),
                contentDescription = null,
                modifier = Modifier.size(textScaled(WEB_ICON))
            )
            Spacer(Modifier.size(6.dp))
            Text(text = text, style = StrideTextStyles.buttonSmall.wrapping(), textAlign = TextAlign.Center)
        }
    }
}

/** The `.ring`: a stride-orange outline 3 dp outside the card, which takes no room. */
@Composable
private fun Modifier.ring(): Modifier {
    val color = StrideTheme.colors.strideOrange
    return drawWithContent {
        drawContent()
        val width = RING_WIDTH.toPx()
        val out = RING_OFFSET.toPx() + width / 2
        drawRoundRect(
            color = color,
            topLeft = Offset(-out, -out),
            size = Size(size.width + out * 2, size.height + out * 2),
            cornerRadius = CornerRadius(StrideRadius.md.toPx() + out),
            style = Stroke(width)
        )
    }
}

private const val BULLET = "•" // lesson-ok: a typographic bullet, the same in every locale, as the board's list marker

private val BULLET_COLUMN = 18.dp
private val BUTTON_HEIGHT = 48.dp
private val BUTTON_PADDING = PaddingValues(horizontal = 20.dp)
private val RING_WIDTH = 2.dp
private val RING_OFFSET = 3.dp

/** The board's `.ico-xl`. */
private const val GONE_ICON = 44f

/** The board's `.ico-sm`. */
private const val WEB_ICON = 14f
