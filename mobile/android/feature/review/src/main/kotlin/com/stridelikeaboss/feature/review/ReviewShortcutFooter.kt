package com.stridelikeaboss.feature.review

import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.wrapping

/** What the footer says beside its keys; J and K share their words, as the board writes them. */
internal enum class ShortcutHint(val keys: List<ReviewShortcut>, @param:StringRes val text: Int) {
    NEXT_AND_PREVIOUS(
        listOf(ReviewShortcut.NEXT, ReviewShortcut.PREVIOUS),
        DesignR.string.review_footer_next_previous
    ),
    NEXT_FILE(listOf(ReviewShortcut.NEXT_FILE), DesignR.string.review_footer_next_file),
    APPROVE(listOf(ReviewShortcut.APPROVE), DesignR.string.review_footer_approve),
    REQUEST_CHANGES(listOf(ReviewShortcut.REQUEST_CHANGES), DesignR.string.review_footer_request_changes)
}

/**
 * The board's footer under a line: the keys and what they do, then, with
 * [showsApprovalNote], that Approve still asks for a fingerprint or face.
 */
@Composable
internal fun ShortcutFooter(showsApprovalNote: Boolean, padding: PaddingValues, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().testTag(ReviewWorkspaceTags.FOOTER)) {
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        FlowRow(
            modifier = Modifier.fillMaxWidth().padding(padding),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            itemVerticalAlignment = Alignment.CenterVertically
        ) {
            for (hint in ShortcutHint.entries) Hint(hint)
            if (showsApprovalNote) {
                Spacer(Modifier.weight(1f))
                Text(
                    text = stringResource(DesignR.string.review_approve_biometric_android),
                    style = StrideTextStyles.footnote.wrapping(),
                    color = StrideTheme.colors.ink3,
                    modifier = Modifier.testTag(ReviewWorkspaceTags.APPROVAL_NOTE)
                )
            }
        }
    }
}

/** One hint, which TalkBack reads as one: its keys, then its words. */
@Composable
private fun Hint(hint: ShortcutHint) {
    Row(
        modifier = Modifier.semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        for (key in hint.keys) KeyCap(key, KeyCapColors.onPage())
        Text(
            text = stringResource(hint.text),
            style = StrideTextStyles.footnote.wrapping(),
            color = StrideTheme.colors.ink2
        )
    }
}

/** The colours of a [KeyCap]. */
@Immutable
internal data class KeyCapColors(val text: Color, val edge: Color, val fill: Color) {
    companion object {
        /** The board's `.kbd` in the footer and on Request changes. */
        @Composable
        fun onPage(): KeyCapColors = KeyCapColors(
            text = StrideTheme.colors.ink2,
            edge = StrideTheme.colors.line2,
            fill = MaterialTheme.colorScheme.surfaceContainerLow
        )

        /** The cap on Approve: the button's own colour at the board's 0.8, with no fill. */
        @Composable
        fun onMainButton(): KeyCapColors {
            val ink = LocalContentColor.current.copy(alpha = MAIN_BUTTON_OPACITY)
            return KeyCapColors(text = ink, edge = ink, fill = Color.Transparent)
        }

        /** The cap on a disabled button: the disabled colour as it is. */
        @Composable
        fun disabled(): KeyCapColors {
            val ink = LocalContentColor.current
            return KeyCapColors(text = ink, edge = ink, fill = Color.Transparent)
        }

        private const val MAIN_BUTTON_OPACITY = 0.8f
    }
}

/** The design's `.kbd`: the key as it looks on a keyboard, its lower edge thicker. */
@Composable
internal fun KeyCap(shortcut: ReviewShortcut, colors: KeyCapColors, modifier: Modifier = Modifier) {
    Text(
        text = shortcut.cap,
        style = StrideTextStyles.keyCap,
        color = colors.text,
        modifier = modifier
            .background(colors.fill, RoundedCornerShape(StrideRadius.sm))
            .keyEdge(colors.edge)
            .padding(start = 5.dp + EDGE, top = 1.dp + EDGE, end = 5.dp + EDGE, bottom = 1.dp + LOWER_EDGE)
    )
}

private fun Modifier.keyEdge(color: Color): Modifier = drawWithCache {
    val edge = EDGE.toPx()
    val outer = StrideRadius.sm.toPx()
    val ring = Path().apply {
        fillType = PathFillType.EvenOdd
        addRoundRect(RoundRect(0f, 0f, size.width, size.height, CornerRadius(outer)))
        addRoundRect(
            RoundRect(edge, edge, size.width - edge, size.height - LOWER_EDGE.toPx(), CornerRadius(outer - edge))
        )
    }
    onDrawBehind { drawPath(ring, color) }
}

private val EDGE = 1.dp
private val LOWER_EDGE = 1.5.dp
