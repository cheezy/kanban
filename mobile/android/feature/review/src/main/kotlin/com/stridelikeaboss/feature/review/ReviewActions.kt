package com.stridelikeaboss.feature.review

import androidx.annotation.DrawableRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideButtonDefaults
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.dashedBorder
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/** The pinned `.actionbar`: its 32 dp below the buttons sits above the system's navigation bar, over surface-2. */
@Composable
internal fun ActionBar(state: ReviewUiState, onDecide: (ReviewDecision) -> Unit, onOpenOnWeb: () -> Unit) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .background(StrideTheme.colors.surface2)
            .windowInsetsPadding(WindowInsets.navigationBars),
        contentAlignment = Alignment.Center
    ) {
        Column(
            modifier = Modifier
                .widthIn(max = MAX_WIDTH)
                .fillMaxWidth()
                .padding(start = 16.dp, top = 12.dp, end = 16.dp, bottom = 32.dp)
                .testTag(ReviewTags.ACTION_BAR),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            BarButtons(modifier = Modifier.fillMaxWidth()) {
                RequestChangesButton(state, onDecide, BAR_BUTTON, Modifier)
                ApproveHereOrOnWeb(state, onDecide, onOpenOnWeb, BAR_BUTTON, Modifier)
            }
            if (state.needsConnection) NeedsConnection()
        }
    }
}

/** The bar's two `.btn`s, as tall as the taller, side by side at the widths [barWidths] gives. */
@Composable
private fun BarButtons(modifier: Modifier, content: @Composable () -> Unit) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        val gap = BAR_GAP.roundToPx()
        val wants = measurables.map { button -> button.maxIntrinsicWidth(constraints.maxHeight) }
        val widths = barWidths(constraints.maxWidth, gap, wants)
        val height = measurables.zip(widths).maxOf { (button, width) -> button.minIntrinsicHeight(width) }
        val placeables = measurables.zip(widths).map { (button, width) ->
            button.measure(Constraints.fixed(width, maxOf(height, constraints.minHeight)))
        }
        layout(constraints.maxWidth, placeables.maxOf { placeable -> placeable.height }) {
            var x = 0
            placeables.forEach { placeable ->
                placeable.placeRelative(x, 0)
                x += placeable.width + gap
            }
        }
    }
}

/**
 * Equal halves, as the board's `flex: 1` draws them, unless one label wants more than its half and both fit
 * on one line side by side: that one then keeps its line and the other takes what is left.
 */
internal fun barWidths(total: Int, gap: Int, wants: List<Int>): List<Int> {
    val room = total - gap
    val half = room / 2
    val (first, second) = wants
    return when {
        first <= half && second <= half -> listOf(half, room - half)
        first + second > room -> listOf(half, room - half)
        first > half -> listOf(first, room - first)
        else -> listOf(room - second, second)
    }
}

private val BAR_GAP = 8.dp

/** The board's `.inline-actions` at the largest sizes: the buttons follow the files, each across the width. */
@Composable
internal fun InlineActions(state: ReviewUiState, onDecide: (ReviewDecision) -> Unit, onOpenOnWeb: () -> Unit) {
    Column(
        modifier = Modifier.fillMaxWidth().padding(top = 8.dp).testTag(ReviewTags.INLINE_ACTIONS),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        RequestChangesButton(state, onDecide, INLINE_BUTTON, Modifier.fillMaxWidth())
        ApproveHereOrOnWeb(state, onDecide, onOpenOnWeb, INLINE_BUTTON, Modifier.fillMaxWidth())
        if (state.needsConnection) NeedsConnection()
    }
}

/** The tablet header's `.btn`s at its end, the board's 8 dp apart; they wrap, still at the end, in a narrow header. */
@Composable
internal fun HeaderActions(
    state: ReviewUiState,
    onDecide: (ReviewDecision) -> Unit,
    onOpenOnWeb: () -> Unit,
    modifier: Modifier = Modifier
) {
    Column(
        modifier = modifier.testTag(ReviewWorkspaceTags.HEADER_ACTIONS),
        horizontalAlignment = Alignment.End,
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            RequestChangesButton(state, onDecide, HEADER_BUTTON, Modifier)
            ApproveHereOrOnWeb(state, onDecide, onOpenOnWeb, HEADER_BUTTON, Modifier)
        }
        if (state.needsConnection) NeedsConnection(Modifier)
    }
}

/** Why both buttons wait while offline; each button already says it, so TalkBack reads it there only. */
@Composable
private fun NeedsConnection(modifier: Modifier = Modifier.fillMaxWidth()) {
    Text(
        text = stringResource(DesignR.string.now_needs_connection),
        color = StrideTheme.colors.ink3,
        style = MaterialTheme.typography.bodySmall,
        modifier = modifier.clearAndSetSemantics { testTag = ReviewTags.NEEDS_CONNECTION }
    )
}

/** A `.btn`'s height and padding, and what its board draws on Request changes and on Approve: icons, or keys. */
private class ButtonSize(
    val minHeight: Dp,
    val padding: PaddingValues,
    @param:DrawableRes val returnIcon: Int? = null,
    @param:DrawableRes val approveIcon: Int? = null,
    val showsKeys: Boolean = false
)

private val BAR_BUTTON = ButtonSize(
    48.dp,
    PaddingValues(horizontal = 20.dp),
    R.drawable.ic_review_return,
    R.drawable.ic_review_fingerprint
)
private val INLINE_BUTTON = ButtonSize(
    44.dp,
    PaddingValues(horizontal = 16.dp, vertical = 12.dp),
    approveIcon = R.drawable.ic_review_fingerprint
)
private val HEADER_BUTTON = ButtonSize(48.dp, PaddingValues(horizontal = 20.dp), showsKeys = true)

@Composable
private fun RequestChangesButton(
    state: ReviewUiState,
    onDecide: (ReviewDecision) -> Unit,
    size: ButtonSize,
    modifier: Modifier
) {
    val enabled = state.canRequestChanges
    DisabledLook(enabled) {
        OutlinedButton(
            onClick = { onDecide(ReviewDecision.REQUEST_CHANGES) },
            enabled = enabled,
            shape = CircleShape,
            colors = outlinedColors(),
            border = if (enabled) BorderStroke(1.dp, MaterialTheme.colorScheme.outline) else null,
            contentPadding = size.padding,
            modifier = modifier.pill(
                enabled,
                size.minHeight
            ).waiting(state.needsConnection).testTag(ReviewTags.REQUEST_CHANGES)
        ) {
            ButtonLabel(size.returnIcon, stringResource(DesignR.string.review_request_changes))
            if (size.showsKeys) {
                ButtonKey(
                    ReviewShortcut.REQUEST_CHANGES,
                    if (enabled) KeyCapColors.onPage() else KeyCapColors.disabled()
                )
            }
        }
    }
}

@Composable
private fun ApproveButton(
    state: ReviewUiState,
    onDecide: (ReviewDecision) -> Unit,
    size: ButtonSize,
    modifier: Modifier
) {
    val enabled = state.canApprove
    DisabledLook(enabled) {
        Button(
            onClick = { onDecide(ReviewDecision.APPROVE) },
            enabled = enabled,
            shape = CircleShape,
            colors = StrideButtonDefaults.mainColors(),
            contentPadding = size.padding,
            modifier = modifier.pill(enabled, size.minHeight).waiting(state.needsConnection).testTag(ReviewTags.APPROVE)
        ) {
            ButtonLabel(size.approveIcon, stringResource(DesignR.string.review_approve))
            if (size.showsKeys) {
                ButtonKey(
                    ReviewShortcut.APPROVE,
                    if (enabled) KeyCapColors.onMainButton() else KeyCapColors.disabled()
                )
            }
        }
    }
}

/** Approve, or AndroidLarge's Approve on tablet or web in its place while the large-change guard shows. */
@Composable
private fun ApproveHereOrOnWeb(
    state: ReviewUiState,
    onDecide: (ReviewDecision) -> Unit,
    onOpenOnWeb: () -> Unit,
    size: ButtonSize,
    modifier: Modifier
) {
    if (state.approvesElsewhere) {
        WebButton(state.canOpenOnWeb, onOpenOnWeb, size, modifier)
    } else {
        ApproveButton(state, onDecide, size, modifier)
    }
}

/** The board's outlined `.btn` at 14 sp with its external-link `.ico-sm`; TalkBack reads its hint as the action. */
@Composable
private fun WebButton(enabled: Boolean, onOpenOnWeb: () -> Unit, size: ButtonSize, modifier: Modifier) {
    val hint = stringResource(DesignR.string.review_approve_elsewhere_hint)
    DisabledLook(enabled) {
        OutlinedButton(
            onClick = onOpenOnWeb,
            enabled = enabled,
            shape = CircleShape,
            colors = outlinedColors(),
            border = if (enabled) BorderStroke(1.dp, MaterialTheme.colorScheme.outline) else null,
            contentPadding = size.padding,
            modifier = modifier
                .semantics {
                    if (enabled) {
                        onClick(label = hint) {
                            onOpenOnWeb()
                            true
                        }
                    }
                }
                .pill(enabled, size.minHeight)
                .testTag(ReviewTags.OPEN_ON_WEB)
        ) {
            Icon(
                painterResource(R.drawable.ic_review_external),
                contentDescription = null,
                modifier = Modifier.size(textScaled(WEB_ICON))
            )
            Spacer(Modifier.size(6.dp))
            Text(
                text = stringResource(DesignR.string.review_approve_elsewhere),
                style = StrideTextStyles.buttonSmall.wrapping(),
                textAlign = TextAlign.Center
            )
        }
    }
}

/** A button that waits for a connection says so to TalkBack. */
@Composable
private fun Modifier.waiting(needsConnection: Boolean): Modifier {
    val waits = stringResource(DesignR.string.now_needs_connection)
    return semantics { if (needsConnection) stateDescription = waits }
}

/** A disabled button takes no touch, so it keeps no touch area wider than its pill and its dashed edge. */
@Composable
internal fun DisabledLook(enabled: Boolean, content: @Composable () -> Unit) {
    val touchArea = if (enabled) LocalMinimumInteractiveComponentSize.current else Dp.Unspecified
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides touchArea, content = content)
}

/** The `.btn`'s height, and when disabled its dashed `line-input` edge, rounded as the pill is. */
@Composable
internal fun Modifier.pill(enabled: Boolean, minHeight: Dp): Modifier {
    val edge = StrideTheme.colors.lineInput
    return heightIn(min = minHeight)
        .then(if (enabled) Modifier else Modifier.dashedBorder(edge, minHeight / 2))
}

@Composable
private fun RowScope.ButtonLabel(@DrawableRes icon: Int?, text: String) {
    icon?.let { drawable ->
        Icon(painterResource(drawable), contentDescription = null, modifier = Modifier.size(textScaled(BUTTON_ICON)))
        Spacer(Modifier.size(6.dp))
    }
    Text(text = text, style = MaterialTheme.typography.labelLarge.wrapping(), textAlign = TextAlign.Center)
}

/** The key that does what the button does, `.btn`'s 6 dp after its label; TalkBack reads the label alone. */
@Composable
private fun ButtonKey(shortcut: ReviewShortcut, colors: KeyCapColors) {
    Spacer(Modifier.size(6.dp))
    KeyCap(shortcut, colors, Modifier.clearAndSetSemantics {})
}

@Composable
internal fun outlinedColors() = ButtonDefaults.outlinedButtonColors(
    containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
    contentColor = MaterialTheme.colorScheme.onSurface,
    disabledContainerColor = StrideTheme.colors.surfaceSunken,
    disabledContentColor = StrideTheme.colors.ink3
)

private const val BUTTON_ICON = 20f

/** The board's `.ico-sm`. */
private const val WEB_ICON = 14f
