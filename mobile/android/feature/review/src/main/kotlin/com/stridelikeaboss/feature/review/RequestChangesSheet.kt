package com.stridelikeaboss.feature.review

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideButtonDefaults
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.SheetBody
import com.stridelikeaboss.core.designsystem.component.SheetButtons
import com.stridelikeaboss.core.designsystem.component.SheetTextButton
import com.stridelikeaboss.core.designsystem.component.StrideSheet
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** What the Request changes sheet sends back to its view model. */
internal class RequestChangesActions(
    val onType: (String) -> Unit,
    val onAdd: (ChangesFinding) -> Unit,
    val onSend: () -> Unit,
    val onDismiss: () -> Unit,
    val onDismissPlan: () -> Unit,
    val onSeePlans: () -> Unit
)

/**
 * AndroidChanges' sheet over the review while [state] names a review: the
 * task, the notes under their label, a chip per failed verdict, and Cancel and
 * Send. The field is not focused when the sheet opens, and while the notes are
 * on their way the sheet stays open.
 */
@Composable
internal fun RequestChangesSheet(state: RequestChangesUiState, actions: RequestChangesActions) {
    val target = state.target ?: return
    StrideSheet(
        title = stringResource(DesignR.string.review_request_changes),
        onDismissRequest = actions.onDismiss,
        canDismiss = state.canDismiss,
        modifier = Modifier.testTag(ReviewTags.CHANGES_SHEET)
    ) {
        SheetBody {
            ChangesTask(target)
            ChangesField(
                text = state.text,
                readOnly = state.readOnly,
                onType = actions.onType,
                modifier = Modifier.fillMaxWidth().testTag(ReviewTags.CHANGES_FIELD)
            )
            ChangesChips(state.chips, actions.onAdd)
            Dictate()
            state.message?.let { line -> ChangesMessage(line) }
            state.footnote?.let { footnote -> ChangesFootnote(footnote) }
            if (state.planRequired) PlanNotice(actions.onSeePlans, actions.onDismissPlan)
        }
        ChangesButtons(state, actions)
    }
}

/** The `.row.meta` under the title: the task's identifier and its title, read as one. */
@Composable
private fun ChangesTask(target: ChangesTarget) {
    Row(
        modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Text(
            text = target.identifier,
            color = StrideTheme.colors.ink3,
            style = StrideTextStyles.code,
            modifier = Modifier.alignByBaseline()
        )
        Text(
            text = target.title,
            color = StrideTheme.colors.ink3,
            style = StrideTextStyles.footnote.wrapping(),
            modifier = Modifier.weight(1f).alignByBaseline()
        )
    }
}

/**
 * The Android `.input` under its label: six lines on the card colour, 4 dp
 * corners and 14 by 16 dp inside. The label is drawn inside the field's node,
 * so TalkBack reads it as the field's label, once.
 */
@Composable
private fun ChangesField(text: String, readOnly: Boolean, onType: (String) -> Unit, modifier: Modifier) {
    val interaction = remember { MutableInteractionSource() }
    val scheme = MaterialTheme.colorScheme
    val colors = OutlinedTextFieldDefaults.colors(
        focusedContainerColor = scheme.surfaceContainerLow,
        unfocusedContainerColor = scheme.surfaceContainerLow
    )
    val shape = MaterialTheme.shapes.extraSmall
    BasicTextField(
        value = text,
        onValueChange = onType,
        readOnly = readOnly,
        minLines = FIELD_LINES,
        textStyle = MaterialTheme.typography.bodyLarge.merge(color = scheme.onSurface),
        cursorBrush = SolidColor(scheme.primary),
        interactionSource = interaction,
        modifier = modifier
    ) { field ->
        Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = stringResource(DesignR.string.review_changes_field),
                color = StrideTheme.colors.ink2,
                style = StrideTextStyles.fieldLabel.wrapping()
            )
            // A Column lets its children shrink; the box keeps the field the sheet's full width.
            Box(modifier = Modifier.fillMaxWidth(), propagateMinConstraints = true) {
                OutlinedTextFieldDefaults.DecorationBox(
                    value = text,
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

/** The `.chip` row: one chip per failed verdict with a note, which adds the note once. */
@Composable
private fun ChangesChips(chips: List<ChangesChip>, onAdd: (ChangesFinding) -> Unit) {
    if (chips.isEmpty()) return
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        chips.forEach { chip -> FindingChip(chip, onAdd) }
    }
}

/** A `.chip`: 32 dp tall in a 48 dp target, the line round it, `ink-2`, and `ink-3` once its note is in. */
@Composable
private fun FindingChip(chip: ChangesChip, onAdd: (ChangesFinding) -> Unit) {
    val ink = if (chip.enabled) StrideTheme.colors.ink2 else StrideTheme.colors.ink3
    Surface(
        onClick = { onAdd(chip.finding) },
        enabled = chip.enabled,
        shape = CircleShape,
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        contentColor = ink,
        border = BorderStroke(1.dp, StrideTheme.colors.line),
        modifier = Modifier.testTag(ReviewTags.CHANGES_CHIP)
    ) {
        Box(
            modifier = Modifier.heightIn(min = textScaled(CHIP_HEIGHT)).padding(horizontal = 12.dp),
            contentAlignment = Alignment.Center
        ) {
            Text(text = reviewString(chip.label), style = StrideTextStyles.footnote.wrapping())
        }
    }
}

/** The dictate hint: the keyboard's own microphone, which needs nothing of the app's. */
@Composable
private fun Dictate() {
    Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(
            painter = painterResource(R.drawable.ic_review_mic),
            contentDescription = null,
            tint = StrideTheme.colors.ink3,
            modifier = Modifier.size(textScaled(SMALL_ICON))
        )
        Text(
            text = stringResource(DesignR.string.review_changes_dictate),
            color = StrideTheme.colors.ink3,
            style = StrideTextStyles.footnote.wrapping()
        )
    }
}

/** Why Send waits or why the last send failed, announced when it changes. */
@Composable
private fun ChangesMessage(line: ChangesLine) {
    Text(
        text = stringResource(line.message),
        color = if (line.warns) StrideTheme.colors.stBlocked else StrideTheme.colors.ink2,
        style = MaterialTheme.typography.bodySmall.wrapping(),
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }.testTag(ReviewTags.CHANGES_MESSAGE)
    )
}

@Composable
private fun ChangesFootnote(footnote: ReviewText) {
    Text(
        text = reviewString(footnote),
        color = StrideTheme.colors.ink3,
        style = StrideTextStyles.footnote.wrapping()
    )
}

/** Cancel and Send at the row's end; Send is the main `.btn-primary`, dashed while it waits. */
@Composable
private fun ChangesButtons(state: RequestChangesUiState, actions: RequestChangesActions) {
    SheetButtons {
        SheetTextButton(
            text = stringResource(DesignR.string.now_reply_cancel),
            onClick = actions.onDismiss,
            enabled = state.canDismiss,
            modifier = Modifier.testTag(ReviewTags.CHANGES_CANCEL)
        )
        DisabledLook(state.canSend) {
            Button(
                onClick = actions.onSend,
                enabled = state.canSend,
                shape = CircleShape,
                colors = StrideButtonDefaults.mainColors(),
                contentPadding = PaddingValues(horizontal = 20.dp),
                modifier = Modifier.pill(state.canSend, BUTTON_HEIGHT).testTag(ReviewTags.CHANGES_SEND)
            ) {
                Text(
                    text = stringResource(DesignR.string.now_reply_send),
                    style = MaterialTheme.typography.labelLarge.wrapping()
                )
            }
        }
    }
}

/**
 * AndroidChanges' sent `.toast`: ink, the task and who picks the changes up,
 * and Next, announced when it appears. It floats or lies flat by its
 * [elevation], as [ApprovedToast] does.
 */
@Composable
internal fun ChangesRequestedToast(
    notice: ChangesRequestedNotice,
    onNext: () -> Unit,
    modifier: Modifier = Modifier,
    elevation: Dp = TOAST_ELEVATION
) {
    Surface(
        shape = RoundedCornerShape(StrideRadius.sm),
        color = StrideTheme.colors.ink,
        contentColor = MaterialTheme.colorScheme.surfaceContainerLow,
        shadowElevation = elevation,
        modifier = modifier.fillMaxWidth().testTag(ReviewTags.CHANGES_SENT)
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(
                text = reviewString(notice.text),
                style = MaterialTheme.typography.bodyMedium.wrapping(),
                modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite }
            )
            TextButton(
                onClick = onNext,
                colors = ButtonDefaults.textButtonColors(contentColor = LocalContentColor.current),
                modifier = Modifier.heightIn(min = BUTTON_HEIGHT).testTag(ReviewTags.NEXT)
            ) {
                Text(
                    text = stringResource(DesignR.string.review_next),
                    style = StrideTextStyles.buttonText.wrapping(),
                    textDecoration = TextDecoration.Underline
                )
            }
        }
    }
}

private const val FIELD_LINES = 6
private const val CHIP_HEIGHT = 32f
private const val SMALL_ICON = 14f
private val BUTTON_HEIGHT = 48.dp
