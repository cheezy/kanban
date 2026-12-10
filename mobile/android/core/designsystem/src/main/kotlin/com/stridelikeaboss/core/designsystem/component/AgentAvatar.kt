package com.stridelikeaboss.core.designsystem.component

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/** The design's three avatar sizes: `.av` (36), `.av-xs` (28) and `.av-sm` (22). */
public enum class AvatarSize(internal val side: Float, internal val cornerRadius: Dp) {
    Regular(36f, 8.dp),
    Medium(28f, 8.dp),
    Small(22f, 5.dp)
}

/**
 * An agent's or a person's initials on the colour of its family: a rounded
 * square for an agent, a circle for a person. TalkBack reads the name, which
 * is the server's text and shown as is. The design's text sizes (14, 11, 10)
 * fall on the nearest styles: subheadline, footnote and the label style.
 * Android departs from the design's solid fills: it draws the initials in
 * the family's ink on the family's soft fill, a pair held to 4.5:1 in both
 * themes.
 */
@Composable
public fun AgentAvatar(
    content: AgentAvatarContent,
    modifier: Modifier = Modifier,
    size: AvatarSize = AvatarSize.Regular
) {
    val colors = StrideTheme.colors
    val family = content.family
    val shape = content.shape(size)
    val side = textScaled(size.side)
    Box(
        modifier =
            modifier
                .sizeIn(minWidth = side, minHeight = side)
                .background(family.fill(colors), shape)
                .clearAndSetSemantics { contentDescription = content.name },
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = content.initials(currentLocale()).orEmpty(),
            color = family.ink(colors),
            style = initialsStyle(size),
            softWrap = false,
            modifier = Modifier.padding(2.dp)
        )
    }
}

@Composable
private fun initialsStyle(size: AvatarSize): TextStyle = when (size) {
    AvatarSize.Regular -> MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold)
    AvatarSize.Medium -> MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.SemiBold)
    AvatarSize.Small -> StrideTextStyles.label
}
