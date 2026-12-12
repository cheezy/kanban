package com.stridelikeaboss.core.designsystem.component

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The design's `.notice`: [icon] in [tone]'s ink and [text] on its soft fill,
 * which TalkBack announces when it appears. With [onClose] it ends in a 48 dp
 * Close, as the Main artboard's notice after an action does.
 */
@Composable
public fun StrideNotice(
    text: String,
    @DrawableRes icon: Int,
    tone: StatusTone,
    modifier: Modifier = Modifier,
    onClose: (() -> Unit)? = null
) {
    val colors = StrideTheme.colors
    val filled = modifier
        .fillMaxWidth()
        .background(tone.fill(colors), RoundedCornerShape(StrideRadius.lg))
    val sign: @Composable (Modifier) -> Unit = { placed ->
        Icon(
            painter = painterResource(icon),
            contentDescription = null,
            tint = tone.ink(colors),
            modifier = placed.size(textScaled(ICON))
        )
    }
    val sentence: @Composable (Modifier) -> Unit = { placed ->
        Text(
            text = text,
            color = MaterialTheme.colorScheme.onSurface,
            style = MaterialTheme.typography.bodyMedium.wrapping(),
            modifier = placed.semantics { liveRegion = LiveRegionMode.Polite }
        )
    }
    if (onClose == null) {
        Row(
            modifier = filled.padding(12.dp).semantics(mergeDescendants = true) {},
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            sign(Modifier.padding(top = 1.dp))
            sentence(Modifier.weight(1f))
        }
    } else {
        Row(
            modifier = filled.padding(start = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            sign(Modifier)
            sentence(Modifier.weight(1f).padding(vertical = 12.dp))
            IconButton(onClick = onClose, modifier = Modifier.size(48.dp)) {
                Icon(
                    painter = painterResource(R.drawable.ic_close),
                    contentDescription = stringResource(R.string.shell_close),
                    tint = colors.ink2,
                    modifier = Modifier.size(20.dp)
                )
            }
        }
    }
}

/**
 * The design's titled `.notice` (Review's Already decided and Resubmitted): a
 * [title] over [text], an optional [detail] line and an optional [action],
 * stacked on [tone]'s soft fill, which TalkBack announces when it appears.
 */
@Composable
public fun StrideNotice(
    title: String,
    text: String,
    tone: StatusTone,
    modifier: Modifier = Modifier,
    detail: String? = null,
    action: (@Composable () -> Unit)? = null
) {
    val colors = StrideTheme.colors
    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(tone.fill(colors), RoundedCornerShape(StrideRadius.lg))
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Column(
            modifier = Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
            verticalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Text(text = title, color = colors.ink, style = StrideTextStyles.noticeTitle.wrapping())
            Text(text = text, color = colors.ink2, style = StrideTextStyles.footnote.wrapping())
            detail?.let { line -> Text(text = line, color = colors.ink2, style = StrideTextStyles.footnote.wrapping()) }
        }
        action?.invoke()
    }
}

private const val ICON = 20f
