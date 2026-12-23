package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideButtonDefaults
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.dashedBorder
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The Board artboard's `.actionbar` in promote mode: the Review them before
 * Done switch, the offline line and Clear beside Move, pinned under the list.
 */
@Composable
internal fun PromoteBar(state: BoardsUiState, actions: BoardsActions, modifier: Modifier = Modifier) {
    Box(
        modifier
            .fillMaxWidth()
            .background(StrideTheme.colors.surface2)
            .windowInsetsPadding(WindowInsets.navigationBars)
            .testTag(BoardsTags.PROMOTE_BAR),
        contentAlignment = Alignment.TopCenter
    ) {
        Column(
            modifier = Modifier.widthIn(max = MAX_WIDTH).fillMaxWidth().padding(16.dp, 12.dp, 16.dp, 32.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            ReviewSwitch(state.needsReview, state.canChangePicks, actions.setReview)
            if (state.showsOfflineNote) {
                Text(
                    stringResource(DesignR.string.boards_promote_offline),
                    color = StrideTheme.colors.ink3,
                    style = StrideTextStyles.footnote.wrapping(),
                    modifier = Modifier.testTag(BoardsTags.PROMOTE_OFFLINE)
                )
            }
            PromoteButtons(state, actions)
        }
    }
}

/** The `.row` of a label that grows and the switch at its end, one Switch node for TalkBack. */
@Composable
private fun ReviewSwitch(checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .toggleable(value = checked, enabled = enabled, role = Role.Switch, onValueChange = onChange)
            .testTag(BoardsTags.PROMOTE_REVIEW),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                stringResource(DesignR.string.boards_promote_review),
                color = StrideTheme.colors.ink,
                style = StrideTextStyles.subheadline.wrapping()
            )
            Text(
                stringResource(DesignR.string.boards_promote_review_detail),
                color = StrideTheme.colors.ink3,
                style = StrideTextStyles.menuHeading.wrapping()
            )
        }
        Switch(
            checked = checked,
            onCheckedChange = null,
            enabled = enabled,
            colors = SwitchDefaults.colors(
                checkedTrackColor = StrideTheme.colors.strideOrangeInk,
                checkedBorderColor = Color.Transparent,
                checkedThumbColor = StrideTheme.colors.surface,
                uncheckedTrackColor = StrideTheme.colors.surfaceSunken,
                uncheckedBorderColor = StrideTheme.colors.lineInput,
                uncheckedThumbColor = StrideTheme.colors.ink3
            )
        )
    }
}

/** Clear and Move side by side, stacked from the design's extra-large text. */
@Composable
private fun PromoteButtons(state: BoardsUiState, actions: BoardsActions) {
    val clear: @Composable (Modifier) -> Unit = { width -> ClearButton(state.canChangePicks, actions.clear, width) }
    val move: @Composable (Modifier) -> Unit = { width ->
        MoveButton(boardsString(state.moveText), state.canMove, actions.move, width)
    }
    if (PromoteBarLayout.stacks(LocalDensity.current.fontScale)) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            move(Modifier.fillMaxWidth())
            clear(Modifier.fillMaxWidth())
        }
    } else {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            clear(Modifier.weight(1f))
            move(Modifier.weight(1f))
        }
    }
}

@Composable
private fun ClearButton(enabled: Boolean, onClick: () -> Unit, modifier: Modifier) {
    OutlinedButton(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier.pill(enabled).testTag(BoardsTags.PROMOTE_CLEAR),
        shape = CircleShape,
        colors = ButtonDefaults.outlinedButtonColors(
            containerColor = StrideTheme.colors.surface,
            contentColor = StrideTheme.colors.ink,
            disabledContainerColor = StrideTheme.colors.surfaceSunken,
            disabledContentColor = StrideTheme.colors.ink3
        ),
        border = if (enabled) BorderStroke(1.dp, StrideTheme.colors.lineInput) else null,
        contentPadding = PILL_PADDING
    ) { ButtonLabel(stringResource(DesignR.string.boards_promote_clear)) }
}

@Composable
private fun MoveButton(text: String, enabled: Boolean, onClick: () -> Unit, modifier: Modifier) {
    Button(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier.pill(enabled).testTag(BoardsTags.PROMOTE_MOVE),
        shape = CircleShape,
        colors = StrideButtonDefaults.mainColors(),
        contentPadding = PILL_PADDING
    ) { ButtonLabel(text) }
}

@Composable
private fun ButtonLabel(text: String) {
    Text(text, textAlign = TextAlign.Center, style = MaterialTheme.typography.labelLarge.wrapping())
}

/** The `.btn`'s 48 dp pill, with `.btn[disabled]`'s dashed `line-input` edge. */
@Composable
private fun Modifier.pill(enabled: Boolean): Modifier {
    val sized = heightIn(min = 48.dp)
    return if (enabled) sized else sized.dashedBorder(StrideTheme.colors.lineInput, 24.dp)
}

private val PILL_PADDING = PaddingValues(horizontal = 20.dp)

/** When the bar's buttons stack. */
internal object PromoteBarLayout {
    /** From the design's extra-large text half a bar's width no longer holds "Move 100 to Ready". */
    private const val STACK_SCALE = 1.5f

    fun stacks(fontScale: Float): Boolean = fontScale >= STACK_SCALE
}
