package com.stridelikeaboss.feature.agents

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.AgentAvatar
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.AvatarSize
import com.stridelikeaboss.core.designsystem.component.TonePill
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The board's `.agent`: the avatar, the name with what it works on and when it
 * was last active, and the pill, read by TalkBack as one sentence. A row opens
 * nothing; a later row draws the 1 dp `line` above it inside its padding.
 */
@Composable
internal fun AgentRow(row: AgentRowContent, first: Boolean, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    val line = MaterialTheme.colorScheme.outlineVariant
    Row(
        modifier = modifier
            .fillMaxWidth()
            .then(if (first) Modifier else Modifier.lineAbove(line))
            .semantics(mergeDescendants = true) {}
            .testTag(AgentsTags.ROW)
            .heightIn(min = ROW_HEIGHT)
            .padding(start = 14.dp, end = 14.dp, top = 10.dp + if (first) 0.dp else LINE, bottom = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(Modifier.clearAndSetSemantics {}) {
            AgentAvatar(AgentAvatarContent(row.name), size = AvatarSize.Regular)
        }
        AgentRowLayout(Modifier.weight(1f)) {
            Column {
                Text(
                    text = row.name,
                    color = MaterialTheme.colorScheme.onSurface,
                    style = StrideTextStyles.buttonText.wrapping()
                )
                row.summary?.let { summary ->
                    Text(
                        text = withCode(agentsString(summary), row.identifier),
                        color = colors.ink3,
                        style = StrideTextStyles.footnote.wrapping()
                    )
                }
                Text(
                    text = agentsString(row.activity),
                    color = colors.ink3,
                    style = StrideTextStyles.footnote.wrapping()
                )
            }
            TonePill(text = stringResource(row.chip.label), tone = row.chip.tone)
        }
    }
}

/** [text] with [code], the task's identifier, in the board's `.ident` mono. */
private fun withCode(text: String, code: String?): AnnotatedString {
    val start = code?.let(text::indexOf) ?: -1
    if (code == null || start < 0) return AnnotatedString(text)
    return buildAnnotatedString {
        append(text.substring(0, start))
        withStyle(StrideTextStyles.code.toSpanStyle()) { append(code) }
        append(text.substring(start + code.length))
    }
}

/**
 * The text and the pill on one row, the text taking what the pill leaves; or,
 * when that is less than half the row, as the largest German text makes it,
 * the pill on a line of its own under the text, at its start. Half, not the
 * longest word: the text hyphenates, so its narrowest width is one syllable.
 */
@Composable
private fun AgentRowLayout(modifier: Modifier, content: @Composable () -> Unit) {
    Layout(content = content, modifier = modifier) { measurables, constraints ->
        val (text, pill) = measurables
        val gap = 12.dp.roundToPx()
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val pillPlaceable = pill.measure(loose)
        val width = constraints.maxWidth
        val besidePill = width - pillPlaceable.width - gap
        val oneRow = besidePill * 2 >= width
        val textWidth = if (oneRow) besidePill else width
        val textPlaceable = text.measure(loose.copy(minWidth = textWidth, maxWidth = textWidth))
        val height =
            if (oneRow) {
                maxOf(textPlaceable.height, pillPlaceable.height)
            } else {
                textPlaceable.height + PILL_GAP.roundToPx() + pillPlaceable.height
            }
        layout(width, height) {
            if (oneRow) {
                textPlaceable.placeRelative(0, (height - textPlaceable.height) / 2)
                pillPlaceable.placeRelative(textWidth + gap, (height - pillPlaceable.height) / 2)
            } else {
                textPlaceable.placeRelative(0, 0)
                pillPlaceable.placeRelative(0, textPlaceable.height + PILL_GAP.roundToPx())
            }
        }
    }
}

/** The board's `.agent + .agent` border: a 1 dp line along the row's top edge. */
private fun Modifier.lineAbove(line: Color): Modifier = drawBehind {
    val y = LINE.toPx() / 2
    drawLine(line, Offset(0f, y), Offset(size.width, y), strokeWidth = LINE.toPx())
}

private val ROW_HEIGHT = 64.dp
private val LINE = 1.dp
private val PILL_GAP = 6.dp
