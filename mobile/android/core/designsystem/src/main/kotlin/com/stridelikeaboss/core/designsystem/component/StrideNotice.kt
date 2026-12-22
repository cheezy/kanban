package com.stridelikeaboss.core.designsystem.component

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme

/**
 * The design's `.notice`: [icon] in [tone]'s ink and [text] on its soft fill,
 * which TalkBack announces when it appears. An optional [title], [detail] and
 * [action] stack with the text 4 dp apart, as AndroidLarge's guard draws them;
 * with [onClose] it ends in a 48 dp Close, as Main's notice after an action does.
 */
@Composable
public fun StrideNotice(
    text: String,
    @DrawableRes icon: Int,
    tone: StatusTone,
    modifier: Modifier = Modifier,
    onClose: (() -> Unit)? = null,
    title: String? = null,
    detail: String? = null,
    action: (@Composable () -> Unit)? = null
) {
    val colors = StrideTheme.colors
    val filled = modifier
        .fillMaxWidth()
        .background(tone.fill(colors), RoundedCornerShape(StrideRadius.lg))
    // The words read as one: the row merges them without a Close, their own column with one.
    val sentence: @Composable (Modifier, Modifier) -> Unit = { placed, words ->
        Column(modifier = placed, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Column(
                modifier = words.semantics { liveRegion = LiveRegionMode.Polite },
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                title?.let { line ->
                    Text(text = line, color = colors.ink, style = StrideTextStyles.noticeTitle.wrapping())
                }
                Text(
                    text = text,
                    color = MaterialTheme.colorScheme.onSurface,
                    style = MaterialTheme.typography.bodyMedium.wrapping()
                )
                detail?.let { line ->
                    Text(
                        text = line,
                        color = MaterialTheme.colorScheme.onSurface,
                        style = MaterialTheme.typography.bodyMedium.wrapping()
                    )
                }
            }
            action?.invoke()
        }
    }
    if (onClose == null) {
        Row(
            modifier = filled.padding(12.dp).semantics(mergeDescendants = true) {},
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            NoticeIcon(icon, tone, Modifier.padding(top = 1.dp))
            sentence(Modifier.weight(1f), Modifier)
        }
    } else {
        Row(
            modifier = filled.padding(start = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            NoticeIcon(icon, tone)
            sentence(Modifier.weight(1f).padding(vertical = 12.dp), Modifier.semantics(mergeDescendants = true) {})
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

/**
 * The design's `.notice` whose words are more than a sentence (Target's Why
 * it's at risk): [icon] beside a [title], a heading to TalkBack, over
 * [content], 6 dp apart, whose parts read one by one.
 */
@Composable
public fun StrideNotice(
    title: String,
    @DrawableRes icon: Int,
    tone: StatusTone,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit
) {
    val colors = StrideTheme.colors
    Row(
        modifier = modifier
            .fillMaxWidth()
            .background(tone.fill(colors), RoundedCornerShape(StrideRadius.lg))
            .padding(12.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        NoticeIcon(icon, tone, Modifier.padding(top = 1.dp))
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = title,
                color = colors.ink,
                style = StrideTextStyles.noticeTitle.wrapping(),
                modifier = Modifier.semantics { heading() }
            )
            content()
        }
    }
}

@Composable
private fun NoticeIcon(@DrawableRes icon: Int, tone: StatusTone, modifier: Modifier = Modifier) {
    Icon(
        painter = painterResource(icon),
        contentDescription = null,
        tint = tone.ink(StrideTheme.colors),
        modifier = modifier.size(textScaled(ICON))
    )
}

private const val ICON = 20f
