package com.stridelikeaboss.feature.now

import androidx.annotation.StringRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideButtonDefaults
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * A card's button, the AndroidMain board's `.btn`: a 48 dp pill, or a 40 dp
 * one on the problem cards, in ink for opening a review and outlined
 * otherwise. Disabled, it takes the design's `.btn[disabled]` look, a sunken
 * fill and a dashed border, and TalkBack hears why only when [needsConnection].
 */
@Composable
internal fun NowButton(
    action: NowAction,
    small: Boolean,
    enabled: Boolean,
    needsConnection: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    PillButton(
        text = stringResource(action.label),
        primary = action.isPrimary,
        small = small,
        enabled = enabled,
        needsConnection = needsConnection,
        onClick = onClick,
        modifier = modifier
    )
}

/** The AndroidMain board's `.btn` saying [text], in ink when [primary], with [NowButton]'s sizes and disabled look. */
@Composable
internal fun PillButton(
    text: String,
    primary: Boolean,
    small: Boolean,
    enabled: Boolean,
    needsConnection: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val waits = stringResource(DesignR.string.now_needs_connection)
    val height = if (small) SMALL_HEIGHT else HEIGHT
    // Half the one-line height: a pill on one line, as the board's 999px, and
    // a rounded rectangle, not an oval, when a large font wraps the label.
    val corner = height / 2
    val shape = RoundedCornerShape(corner)
    val sized = modifier
        .heightIn(min = height)
        .semantics { if (needsConnection) stateDescription = waits }
        .then(if (enabled) Modifier else Modifier.dashedBorder(StrideTheme.colors.lineInput, corner))
    val padding = PaddingValues(horizontal = if (small) 16.dp else 20.dp)
    val label: @Composable () -> Unit = {
        Text(
            text = text,
            textAlign = TextAlign.Center,
            style = (if (small) StrideTextStyles.buttonSmall else MaterialTheme.typography.labelLarge).wrapping()
        )
    }
    // A disabled button takes no touch, so it keeps no 48 dp touch area around
    // its pill, and the dashed border drawn over it sits on the pill's edge.
    val touchArea = if (enabled) LocalMinimumInteractiveComponentSize.current else Dp.Unspecified
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides touchArea) {
        if (primary) {
            Button(
                onClick = onClick,
                enabled = enabled,
                modifier = sized,
                shape = shape,
                colors = StrideButtonDefaults.mainColors(),
                contentPadding = padding
            ) { label() }
        } else {
            OutlinedButton(
                onClick = onClick,
                enabled = enabled,
                modifier = sized,
                shape = shape,
                colors = ButtonDefaults.outlinedButtonColors(
                    containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
                    contentColor = MaterialTheme.colorScheme.onSurface,
                    disabledContainerColor = StrideTheme.colors.surfaceSunken,
                    disabledContentColor = StrideTheme.colors.ink3
                ),
                border = if (enabled) BorderStroke(1.dp, MaterialTheme.colorScheme.outline) else null,
                contentPadding = padding
            ) { label() }
        }
    }
}

@get:StringRes
private val NowAction.label: Int
    get() = when (this) {
        NowAction.OPEN_REVIEW -> DesignR.string.now_open_review
        NowAction.REPLY -> DesignR.string.now_reply
        NowAction.MOVE_TO_BACKLOG -> DesignR.string.now_move_to_backlog
        NowAction.VIEW_ATTEMPT -> DesignR.string.now_view_attempt
        NowAction.OPEN_ON_WEB -> DesignR.string.now_open_on_web
    }

/** The design's 1 px dashed `line-input` border, drawn over the pill's edge. */
private fun Modifier.dashedBorder(color: Color, corner: Dp): Modifier = drawWithContent {
    drawContent()
    val width = 1.dp.toPx()
    val dash = DASH.toPx()
    drawRoundRect(
        color = color,
        topLeft = Offset(width / 2, width / 2),
        size = Size(size.width - width, size.height - width),
        cornerRadius = CornerRadius(corner.toPx() - width / 2),
        style = Stroke(width = width, pathEffect = PathEffect.dashPathEffect(floatArrayOf(dash, dash)))
    )
}

private val HEIGHT: Dp = 48.dp
private val SMALL_HEIGHT: Dp = 40.dp
private val DASH: Dp = 3.dp
