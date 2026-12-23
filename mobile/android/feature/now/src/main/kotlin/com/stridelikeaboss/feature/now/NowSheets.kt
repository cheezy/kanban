package com.stridelikeaboss.feature.now

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.SheetBody
import com.stridelikeaboss.core.designsystem.component.SheetButtons
import com.stridelikeaboss.core.designsystem.component.SheetTextButton
import com.stridelikeaboss.core.designsystem.component.StrideSheet
import com.stridelikeaboss.core.designsystem.component.currentLocale
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The sheet [NowUiState.sheet] names, over the Now screen, or nothing. */
@Composable
internal fun NowSheetHost(state: NowUiState, onDraft: (String) -> Unit, onSend: () -> Unit, onDismiss: () -> Unit) {
    when (val sheet = state.sheet) {
        is NowSheet.Reply -> ReplySheet(sheet, state.canSendReply, state.replyNote, onDraft, onSend, onDismiss)
        is NowSheet.Attempt -> AttemptSheet(sheet, onDismiss)
        null -> Unit
    }
}

/**
 * The Main artboard's Reply sheet: the task, a six-line field under its
 * label, the line saying why Send waits or why a send failed, and Cancel and
 * Send at the end. The field is not focused when the sheet opens.
 */
@Composable
internal fun ReplySheet(
    sheet: NowSheet.Reply,
    canSend: Boolean,
    note: NowText?,
    onDraft: (String) -> Unit,
    onSend: () -> Unit,
    onDismiss: () -> Unit
) {
    StrideSheet(
        title = stringResource(DesignR.string.now_reply),
        onDismissRequest = onDismiss,
        canDismiss = sheet.canDismiss,
        containerColor = MaterialTheme.colorScheme.surface
    ) {
        SheetBody {
            SheetTask(sheet.identifier, sheet.title)
            ReplyField(
                label = stringResource(DesignR.string.now_reply_field),
                draft = sheet.draft,
                readOnly = sheet.sending,
                onDraft = onDraft,
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag(NowSheetTags.REPLY_FIELD)
            )
            note?.let { line ->
                Text(
                    text = nowString(line),
                    color = StrideTheme.colors.ink3,
                    style = MaterialTheme.typography.bodySmall.wrapping(),
                    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
                )
            }
        }
        SheetButtons {
            SheetTextButton(
                text = stringResource(DesignR.string.now_reply_cancel),
                onClick = onDismiss,
                enabled = sheet.canDismiss
            )
            PillButton(
                text = stringResource(DesignR.string.now_reply_send),
                primary = true,
                small = false,
                enabled = canSend,
                needsConnection = false,
                onClick = onSend
            )
        }
    }
}

/**
 * The Android `.input` under its label: an outlined field on the card colour,
 * 4 dp corners and 14 by 16 dp inside. The label is drawn inside the text
 * field's node, so TalkBack reads it as the field's label, once.
 */
@Composable
private fun ReplyField(
    label: String,
    draft: String,
    readOnly: Boolean,
    onDraft: (String) -> Unit,
    modifier: Modifier = Modifier
) {
    val interaction = remember { MutableInteractionSource() }
    val scheme = MaterialTheme.colorScheme
    val colors = OutlinedTextFieldDefaults.colors(
        focusedContainerColor = scheme.surfaceContainerLow,
        unfocusedContainerColor = scheme.surfaceContainerLow
    )
    val shape = MaterialTheme.shapes.extraSmall
    BasicTextField(
        value = draft,
        onValueChange = onDraft,
        readOnly = readOnly,
        minLines = FIELD_LINES,
        textStyle = MaterialTheme.typography.bodyLarge.merge(color = scheme.onSurface),
        cursorBrush = SolidColor(scheme.primary),
        interactionSource = interaction,
        modifier = modifier
    ) { field ->
        Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(text = label, color = StrideTheme.colors.ink2, style = StrideTextStyles.fieldLabel.wrapping())
            // A Column lets its children shrink; the box keeps the field the sheet's full width.
            Box(modifier = Modifier.fillMaxWidth(), propagateMinConstraints = true) {
                OutlinedTextFieldDefaults.DecorationBox(
                    value = draft,
                    innerTextField = field,
                    enabled = true,
                    singleLine = false,
                    visualTransformation = VisualTransformation.None,
                    interactionSource = interaction,
                    colors = colors,
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
                    container = {
                        OutlinedTextFieldDefaults.Container(
                            enabled = true,
                            isError = false,
                            interactionSource = interaction,
                            colors = colors,
                            shape = shape
                        )
                    }
                )
            }
        }
    }
}

/**
 * The Main artboard's attempt sheet: the goal, its exit code and duration in
 * a bordered box, or why they are not there yet, and the line saying the
 * hook's output stays off the phone. Nothing else of the attempt is shown.
 */
@Composable
internal fun AttemptSheet(sheet: NowSheet.Attempt, onDismiss: () -> Unit) {
    StrideSheet(
        title = stringResource(DesignR.string.now_attempt_title),
        onDismissRequest = onDismiss,
        containerColor = MaterialTheme.colorScheme.surface
    ) {
        SheetBody {
            Text(text = sheet.identifier, color = StrideTheme.colors.ink3, style = StrideTextStyles.code)
            when (val attempt = sheet.attempt) {
                is AttemptState.Shown -> AttemptRows(attempt)

                AttemptState.Loading, AttemptState.Unavailable -> attempt.message?.let { message ->
                    AttemptMessage(message)
                }
            }
            Text(
                text = stringResource(DesignR.string.now_attempt_no_output),
                color = StrideTheme.colors.ink2,
                style = MaterialTheme.typography.bodySmall.wrapping()
            )
        }
        SheetButtons {
            SheetTextButton(text = stringResource(DesignR.string.shell_close), onClick = onDismiss)
        }
    }
}

/** The task a sheet acts on: its identifier over its title. */
@Composable
private fun SheetTask(identifier: String, title: String) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(text = identifier, color = StrideTheme.colors.ink3, style = StrideTextStyles.code)
        Text(
            text = title,
            color = MaterialTheme.colorScheme.onSurface,
            style = StrideTextStyles.sheetTaskTitle.wrapping()
        )
    }
}

@Composable
private fun AttemptRows(attempt: AttemptState.Shown) {
    val line = StrideTheme.colors.line
    val shape = RoundedCornerShape(StrideRadius.lg)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .border(1.dp, line, shape)
            .background(MaterialTheme.colorScheme.surfaceContainerLow, shape)
            .testTag(NowSheetTags.ATTEMPT_BOX)
            // The board's 14 px inside its 1 px border.
            .padding(horizontal = 15.dp)
    ) {
        val locale = currentLocale()
        val duration = remember(attempt, locale) { attempt.durationText(locale) }
        AttemptRow(stringResource(DesignR.string.now_attempt_exit_code), nowString(attempt.exitText))
        HorizontalDivider(color = line)
        AttemptRow(stringResource(DesignR.string.now_attempt_duration), nowString(duration))
    }
}

/** A name and its value at either end of one row, read by TalkBack as one. */
@Composable
private fun AttemptRow(name: String, value: String) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .semantics(mergeDescendants = true) {}
            .padding(vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = name,
            color = StrideTheme.colors.ink2,
            style = MaterialTheme.typography.bodyLarge.wrapping(),
            modifier = Modifier.weight(1f)
        )
        Text(text = value, color = MaterialTheme.colorScheme.onSurface, style = StrideTextStyles.valueMono)
    }
}

@Composable
private fun AttemptMessage(message: NowText) {
    Text(
        text = nowString(message),
        color = StrideTheme.colors.ink2,
        style = MaterialTheme.typography.bodyMedium.wrapping(),
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
    )
}

/** The tags the tests find the sheets' parts by. */
internal object NowSheetTags {
    const val REPLY_FIELD = "now-reply-field"
    const val ATTEMPT_BOX = "now-attempt-box"
}

private const val FIELD_LINES = 6
