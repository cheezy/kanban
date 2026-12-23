package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * A section's verdict: its pill name, or [text], in capitals beside a dot in
 * the state's colour. TalkBack reads a sentence with the section's full name
 * ("Patterns failed"), and a symbol takes the dot's place while the system
 * corrects colours.
 */
@Composable
public fun VerdictPill(verdict: Verdict, modifier: Modifier = Modifier, text: String? = null) {
    val section = stringResource(verdict.section.label)
    VerdictCapsule(
        text = text ?: stringResource(verdict.section.pill),
        reading = stringResource(verdict.state.reading, section),
        state = verdict.state,
        modifier = modifier
    )
}

/** The tablet queue's one pass pill for [count] sections that all passed: "All 4", read as a sentence. */
@Composable
internal fun AllPassedPill(count: Int, modifier: Modifier = Modifier) {
    VerdictCapsule(
        text = pluralStringResource(R.plurals.review_queue_all_passed, count, count),
        reading = pluralStringResource(R.plurals.review_queue_all_passed_reading, count, count),
        state = VerdictState.Passed,
        modifier = modifier
    )
}

@Composable
private fun VerdictCapsule(text: String, reading: String, state: VerdictState, modifier: Modifier) {
    val locale = currentLocale()
    val ink = state.ink(StrideTheme.colors)
    Row(
        modifier =
            modifier
                .heightIn(min = textScaled(PILL_HEIGHT))
                .background(state.fill(StrideTheme.colors), CircleShape)
                .padding(horizontal = 6.dp)
                .clearAndSetSemantics { contentDescription = reading },
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        VerdictMark(state, ink)
        Text(
            text = text.uppercase(locale),
            color = ink,
            style = StrideTextStyles.verdict.wrapping()
        )
    }
}

/** The board's dot, or the verdict's symbol while the system corrects colours. */
@Composable
private fun VerdictMark(state: VerdictState, ink: Color) {
    if (correctsColors()) {
        Icon(
            painterResource(state.symbol),
            contentDescription = null,
            tint = ink,
            modifier = Modifier.size(textScaled(SYMBOL)).testTag(VERDICT_SYMBOL_TAG)
        )
    } else {
        Box(Modifier.size(textScaled(DOT)).background(ink, CircleShape).testTag(VERDICT_DOT_TAG))
    }
}

/** Tests find a pill's mark by these; TalkBack reads the pill, never the mark. */
internal const val VERDICT_DOT_TAG: String = "verdict-dot"
internal const val VERDICT_SYMBOL_TAG: String = "verdict-symbol"

private const val PILL_HEIGHT = 18f
private const val DOT = 6f
private const val SYMBOL = 10f
