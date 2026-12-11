package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * A section's verdict: the section's name in capitals beside a dot, in the
 * state's colour, which TalkBack reads as a sentence ("Patterns failed"). The
 * design's mono 10.5 px at 600 is drawn in the label style, 11 sp at 500:
 * there is no smaller style, and Geist Mono declares no 600, which Compose
 * would draw as a faux bold.
 *
 * [text] replaces the section's name on screen (a review row that already
 * names its section shows "Passed"); TalkBack still reads the sentence.
 */
@Composable
public fun VerdictPill(verdict: Verdict, modifier: Modifier = Modifier, text: String? = null) {
    val colors = StrideTheme.colors
    val section = stringResource(verdict.section.label)
    VerdictCapsule(
        text = text ?: section,
        reading = stringResource(verdict.state.reading, section),
        ink = verdict.state.ink(colors),
        fill = verdict.state.fill(colors),
        modifier = modifier
    )
}

/** One pill for a review whose every section passed: the tablet queue's "All passed". */
@Composable
internal fun AllPassedPill(modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    val text = stringResource(R.string.review_all_passed)
    VerdictCapsule(
        text = text,
        reading = text,
        ink = VerdictState.Passed.ink(colors),
        fill = VerdictState.Passed.fill(colors),
        modifier = modifier
    )
}

@Composable
private fun VerdictCapsule(text: String, reading: String, ink: Color, fill: Color, modifier: Modifier) {
    val locale = currentLocale()
    Row(
        modifier =
            modifier
                .heightIn(min = textScaled(PILL_HEIGHT))
                .background(fill, CircleShape)
                .padding(horizontal = 6.dp)
                .clearAndSetSemantics { contentDescription = reading },
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(Modifier.size(textScaled(DOT)).background(ink, CircleShape))
        Text(
            text = text.uppercase(locale),
            color = ink,
            style = StrideTextStyles.label.wrapping()
        )
    }
}

private const val PILL_HEIGHT = 18f
private const val DOT = 6f
