package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTheme

/** What a `.check` says and does: its state, its TalkBack words and its tap. */
internal class BoardCheckSpec(
    val picked: Boolean,
    val enabled: Boolean,
    val label: String,
    val state: String?,
    val hint: String?,
    val onToggle: () -> Unit
)

/**
 * The board's `.check`: a 20 dp box, ticked in orange while it is on, at
 * [squareInset] from the top of its 48 dp target, which [modifier] sizes and
 * places; TalkBack reads [BoardCheckSpec.hint] as what a double tap does.
 */
@Composable
internal fun BoardCheck(
    spec: BoardCheckSpec,
    tag: String,
    modifier: Modifier,
    contentAlignment: Alignment,
    squareInset: Dp
) {
    val colors = StrideTheme.colors
    Box(
        modifier
            .clickable(enabled = spec.enabled, onClickLabel = spec.hint, role = Role.Checkbox, onClick = spec.onToggle)
            .semantics {
                toggleableState = ToggleableState(spec.picked)
                contentDescription = spec.label
                spec.state?.let { words -> stateDescription = words }
            }
            .testTag(tag),
        contentAlignment = contentAlignment
    ) {
        Box(
            Modifier
                .padding(top = squareInset)
                .size(CHECK_SIZE)
                .background(spec.picked.checkFill(colors.strideOrangeInk), RoundedCornerShape(4.dp))
                .border(
                    2.dp,
                    spec.picked.checkBorder(colors.lineInput, colors.strideOrangeInk),
                    RoundedCornerShape(4.dp)
                ),
            contentAlignment = Alignment.Center
        ) {
            if (spec.picked) {
                Icon(
                    painterResource(R.drawable.ic_boards_tick),
                    contentDescription = null,
                    tint = colors.surface,
                    modifier = Modifier.size(14.dp)
                )
            }
        }
    }
}

private fun Boolean.checkFill(on: Color): Color = if (this) on else Color.Transparent

private fun Boolean.checkBorder(off: Color, on: Color): Color = if (this) on else off

private val CHECK_SIZE = 20.dp
