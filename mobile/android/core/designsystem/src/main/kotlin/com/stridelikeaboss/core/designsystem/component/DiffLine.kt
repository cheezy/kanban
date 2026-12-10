package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideColors
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * A diff line (`.code .ln`): the line number and its + or − in one run, so
 * TalkBack never lands on the marker alone, then the text, which wraps. Added
 * and removed lines sit on their soft status colours. TalkBack reads
 * "Added, line 42" and the text; a line with no number reads its text alone.
 */
@Composable
public fun DiffLine(line: DiffLineContent, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    val number = line.number(currentLocale())
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val style = StrideTextStyles.code
    val gutterWidth =
        remember(measurer, density, style) {
            with(density) { measurer.measure(GUTTER_SAMPLE, style).size.width.toDp() }
        }
    Row(
        modifier =
            modifier
                .fillMaxWidth()
                .background(line.kind.background(colors) ?: Color.Transparent)
                .padding(end = 10.dp)
                .semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        if (number == null) {
            Spacer(Modifier.width(gutterWidth))
        } else {
            val reading = stringResource(line.kind.reading, number)
            Text(
                text = "$number ${line.kind.marker}",
                color = line.kind.numberInk(colors),
                style = StrideTextStyles.code,
                textAlign = TextAlign.End,
                softWrap = false,
                modifier = Modifier.widthIn(min = gutterWidth).clearAndSetSemantics { contentDescription = reading }
            )
        }
        Text(
            text = highlighted(line, colors),
            color = line.kind.textInk(colors),
            style = StrideTextStyles.code,
            modifier = Modifier.weight(1f)
        )
    }
}

private fun highlighted(line: DiffLineContent, colors: StrideColors): AnnotatedString = buildAnnotatedString {
    line.spans.forEach { span ->
        withStyle(SpanStyle(color = span.kind.ink(colors) ?: line.kind.textInk(colors))) { append(span.text) }
    }
}

/**
 * The gutter is as wide as a four-digit number and its marker in the code
 * style, measured at the reader's font scale, so the text column lines up;
 * a longer number widens its own gutter rather than being cut.
 */
private const val GUTTER_SAMPLE = "0000 +"
