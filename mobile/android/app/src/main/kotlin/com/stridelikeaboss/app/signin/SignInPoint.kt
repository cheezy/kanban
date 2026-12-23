package com.stridelikeaboss.app.signin

import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * One thing the app does: a dot in a status colour, which only draws the eye,
 * and a sentence whose first words are bold through the string's `**` marker.
 */
@Composable
internal fun SignInPoint(@StringRes text: Int, dot: Color, modifier: Modifier = Modifier) {
    val style = MaterialTheme.typography.bodyLarge
    val lead = SpanStyle(color = MaterialTheme.colorScheme.onSurface, fontWeight = FontWeight.SemiBold)
    Row(
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.Top,
        modifier = modifier
    ) {
        Box(
            Modifier
                .padding(top = dotLift(style, LocalDensity.current))
                .size(DOT)
                .background(dot, CircleShape)
        )
        Text(
            text = markedText(stringResource(text), lead),
            style = style.wrapping(),
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

/** Puts the dot's middle at the middle of the text's first line, at any font scale. */
private fun dotLift(style: TextStyle, density: Density): Dp = with(density) {
    val line = if (style.lineHeight.isEm) style.fontSize * style.lineHeight.value else style.lineHeight
    ((line.toDp() - DOT) / 2).coerceAtLeast(0.dp)
}

private val DOT = 7.dp
