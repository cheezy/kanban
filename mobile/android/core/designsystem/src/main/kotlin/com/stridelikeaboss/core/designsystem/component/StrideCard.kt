package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * The design's `.dcard` on Android: the card colour with a 1 dp line border,
 * radius 16 (`shapes.large`) and no shadow, its parts [spacing] apart inside
 * [contentPadding]. The `.section` the Agents board groups goals in is the same
 * surface with [SECTION_PADDING]. Given [onClick], the whole card is one
 * button, which Material keeps at least 48 dp. A screen draws a card that is
 * no [DecisionCard], as Now's Ready is empty row, on it.
 */
@Composable
public fun StrideCard(
    modifier: Modifier = Modifier,
    onClick: (() -> Unit)? = null,
    contentPadding: PaddingValues = CARD_PADDING,
    spacing: Dp = 8.dp,
    content: @Composable ColumnScope.() -> Unit
) {
    val shape = MaterialTheme.shapes.large
    val colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)
    val border = BorderStroke(BORDER, MaterialTheme.colorScheme.outlineVariant)
    val body: @Composable ColumnScope.() -> Unit = {
        Column(
            modifier = Modifier.fillMaxWidth().padding(contentPadding),
            verticalArrangement = Arrangement.spacedBy(spacing),
            content = content
        )
    }
    if (onClick == null) {
        Card(modifier = modifier.fillMaxWidth(), shape = shape, colors = colors, border = border, content = body)
    } else {
        Card(
            onClick = onClick,
            modifier = modifier.fillMaxWidth(),
            shape = shape,
            colors = colors,
            border = border,
            content = body
        )
    }
}

/**
 * The card's border. The design's boxes are `border-box`, so their padding
 * starts inside the border; Material draws the border over the content, so
 * each padding here adds the border's width.
 */
private val BORDER = 1.dp

/** `.dcard`'s padding, 14 14 12, inside its border. */
private val CARD_PADDING =
    PaddingValues(start = BORDER + 14.dp, top = BORDER + 14.dp, end = BORDER + 14.dp, bottom = BORDER + 12.dp)

/** `.section`'s padding, 14 on every side, inside its border. */
public val SECTION_PADDING: PaddingValues = PaddingValues(BORDER + 14.dp)
