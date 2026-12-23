package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.constrainWidth
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The Agents board's goals: one `.section` holding each goal, 16 dp apart,
 * every goal after the first under a 1 dp line with 14 dp above its row.
 *
 * A goal is a row, its [StrideProgressBar] and its counts, 8 dp apart. The row
 * holds the identifier, the title, which takes the rest of the row and wraps,
 * and the done fraction ("4" in ink, "/9" in ink-3), or the Hook failed pill in
 * its place, 8 dp apart and centred on one another. When that leaves the title
 * less than its longest word, as the largest text does in German on a phone,
 * the fraction or pill goes on a line of its own 8 dp under the row, at the
 * row's start. The counts are the board's dotted footnotes: a dot in the
 * review or doing ink, 7 dp at the default text size and growing with the text,
 * 5 dp before its text in ink-3, the counts 12 dp apart. Neither the fraction
 * nor the in-progress count is read, since the bar's state reads the same counts.
 *
 * Given [onOpen], each goal is one button that opens it.
 */
@Composable
public fun GoalSection(
    goals: List<GoalContent>,
    modifier: Modifier = Modifier,
    onOpen: ((GoalContent) -> Unit)? = null
) {
    StrideCard(modifier = modifier, contentPadding = SECTION_PADDING, spacing = 16.dp) {
        val line = MaterialTheme.colorScheme.outlineVariant
        goals.forEachIndexed { index, goal ->
            val open = onOpen?.let { { it(goal) } }
            Goal(goal, open, if (index == 0) Modifier else Modifier.ruleAbove(line))
        }
    }
}

@Composable
private fun Goal(goal: GoalContent, onOpen: (() -> Unit)?, modifier: Modifier) {
    val opens =
        if (onOpen == null) {
            Modifier.semantics(mergeDescendants = true) {}
        } else {
            Modifier.clickable(onClick = onOpen)
        }
    Column(
        modifier = modifier.fillMaxWidth().then(opens),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        GoalRow {
            Text(text = goal.identifier, color = StrideTheme.colors.ink3, style = StrideTextStyles.code)
            Text(
                text = goal.title,
                color = MaterialTheme.colorScheme.onSurface,
                style = StrideTextStyles.body.copy(fontWeight = FontWeight.SemiBold).wrapping()
            )
            if (goal.hookFailed) {
                TonePill(text = stringResource(R.string.goal_hook_failed), tone = StatusTone.Blocked)
            } else {
                Fraction(goal.progress)
            }
        }
        StrideProgressBar(goal.progress)
        val counts = goal.counts
        if (counts.isNotEmpty()) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                counts.forEach { count -> Count(count) }
            }
        }
    }
}

@Composable
private fun Fraction(progress: ProgressCounts) {
    Text(
        text =
            progressFraction(
                pluralStringResource(R.plurals.goal_progress_fraction, progress.total, progress.done, progress.total),
                StrideTheme.colors.ink3
            ),
        color = MaterialTheme.colorScheme.onSurface,
        fontWeight = FontWeight.SemiBold,
        // lesson-ok: digits of one width are a font feature, which no generated style carries
        style = StrideTextStyles.body.copy(fontFeatureSettings = "tnum").wrapping(),
        modifier = Modifier.clearAndSetSemantics {}
    )
}

@Composable
private fun Count(count: GoalCount) {
    Row(
        modifier =
            if (count.read) {
                Modifier.semantics { testTag = GOAL_COUNT_TAG }
            } else {
                Modifier.clearAndSetSemantics { testTag = GOAL_COUNT_TAG }
            },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp)
    ) {
        Box(
            Modifier
                .size(textScaled(DOT))
                .background(count.tone.ink(StrideTheme.colors), CircleShape)
        )
        Text(
            text = countText(count),
            color = StrideTheme.colors.ink3,
            style = StrideTextStyles.footnote.wrapping()
        )
    }
}

/** The 1 dp line above a later goal, with 14 dp under it before the goal's row. */
private fun Modifier.ruleAbove(line: Color): Modifier = drawBehind {
    val y = RULE.toPx() / 2
    drawLine(line, Offset(0f, y), Offset(size.width, y), strokeWidth = RULE.toPx())
}.padding(top = RULE + 14.dp)

/**
 * The identifier, the title and the fraction or pill on one row, the title
 * taking what the other two leave; or, when that is less than the title's
 * longest word, the fraction or pill on a line of its own under the row, with
 * its full width. With no bound on its width, as in a horizontal scroll, the row
 * is as wide as its parts on one line.
 */
@Composable
private fun GoalRow(content: @Composable () -> Unit) {
    Layout(content = content) { measurables, constraints ->
        val (identifier, title, trailing) = measurables
        val gap = 8.dp.roundToPx()
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val identifierPlaceable = identifier.measure(loose)
        val trailingPlaceable = trailing.measure(loose)
        val rowWidth =
            if (constraints.hasBoundedWidth) {
                constraints.maxWidth
            } else {
                identifierPlaceable.width + gap + title.maxIntrinsicWidth(constraints.maxHeight) + gap +
                    trailingPlaceable.width
            }
        val besideIdentifier = (rowWidth - identifierPlaceable.width - gap).coerceAtLeast(0)
        val oneRowWidth = besideIdentifier - trailingPlaceable.width - gap
        val oneRow = oneRowWidth >= title.minIntrinsicWidth(constraints.maxHeight)
        val titleWidth = if (oneRow) oneRowWidth else besideIdentifier
        val titlePlaceable = title.measure(loose.copy(minWidth = titleWidth, maxWidth = titleWidth))
        val rowHeight = maxOf(identifierPlaceable.height, titlePlaceable.height)
        val rowHeightWithTrailing = if (oneRow) maxOf(rowHeight, trailingPlaceable.height) else rowHeight
        val height = if (oneRow) rowHeightWithTrailing else rowHeight + gap + trailingPlaceable.height
        layout(constraints.constrainWidth(rowWidth), height) {
            identifierPlaceable.placeRelative(0, (rowHeightWithTrailing - identifierPlaceable.height) / 2)
            val titleX = identifierPlaceable.width + gap
            titlePlaceable.placeRelative(titleX, (rowHeightWithTrailing - titlePlaceable.height) / 2)
            if (oneRow) {
                trailingPlaceable.placeRelative(
                    titleX + titleWidth + gap,
                    (rowHeightWithTrailing - trailingPlaceable.height) / 2
                )
            } else {
                trailingPlaceable.placeRelative(0, rowHeight + gap)
            }
        }
    }
}

/**
 * The [fraction] its one resource gives, with the leading done count left in
 * the text's own ink and weight and the rest in [restInk] at the regular
 * weight. Every locale's fraction starts with the done count; one that did not
 * would draw the whole fraction in [restInk].
 */
public fun progressFraction(fraction: String, restInk: Color): AnnotatedString {
    val done = fraction.takeWhile(Char::isDigit)
    return buildAnnotatedString {
        append(done)
        withStyle(SpanStyle(color = restInk, fontWeight = FontWeight.Normal)) {
            append(fraction.substring(done.length))
        }
    }
}

@Composable
private fun countText(count: GoalCount): String = when (count) {
    is GoalCount.WaitingOnYou -> pluralStringResource(R.plurals.goal_waiting_on_you, count.count, count.count)
    is GoalCount.InProgress -> pluralStringResource(R.plurals.progress_in_progress, count.count, count.count)
}

private val RULE = 1.dp
private const val DOT = 7f

/** Each count's tag: an in-progress count has no text in the semantics tree to find it by. */
internal const val GOAL_COUNT_TAG: String = "goal-count"
