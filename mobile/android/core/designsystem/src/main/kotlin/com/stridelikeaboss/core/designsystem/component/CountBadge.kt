package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import com.stridelikeaboss.core.designsystem.StrideColors
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.text.NumberFormat

/**
 * The design's `.badge`: a count on a stride-orange capsule at least 18 dp
 * wide and tall, 5 dp of padding at its sides, in 11 sp Geist Mono, as the
 * label style draws it without its letter spacing. The design's weight is
 * 700, drawn at 500: Geist Mono declares no 700, which Compose would draw as
 * a faux bold. Its text is the light
 * theme's ink in both themes, as the design's `oklch(18% 0.005 270)` is, which
 * the dark theme's orange holds at more than 4.5:1 too. Nothing shows for zero.
 *
 * TalkBack reads nothing from it: the control it sits on says what the count
 * means, as the navigation bar's Now does in its state.
 */
@Composable
public fun CountBadge(count: Int, modifier: Modifier = Modifier) {
    if (count <= 0) return
    val locale = currentLocale()
    val numbers = remember(locale) { NumberFormat.getIntegerInstance(locale) }
    Box(
        modifier =
            modifier
                .clearAndSetSemantics { testTag = COUNT_BADGE_TAG }
                .defaultMinSize(minWidth = textScaled(BADGE_SIDE), minHeight = textScaled(BADGE_SIDE))
                .background(StrideTheme.colors.strideOrange, CircleShape)
                .padding(horizontal = 5.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = numbers.format(count),
            color = StrideColors.Light.ink,
            style = StrideTextStyles.label.copy(fontWeight = FontWeight.Medium, letterSpacing = 0.em)
        )
    }
}

/** The badge's tag, the one thing its cleared semantics keep, so a test can find whether it shows. */
public const val COUNT_BADGE_TAG: String = "count-badge"

private const val BADGE_SIDE = 18f
