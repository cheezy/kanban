package com.stridelikeaboss.core.designsystem.component

import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideRadius
import com.stridelikeaboss.core.designsystem.StrideTheme
import java.time.Instant
import java.util.Date
import java.util.TimeZone

/**
 * The design's `.notice` for offline: the screen shows what it had at
 * [fetchedAt], a time in the person's 12- or 24-hour setting and [timeZone].
 * TalkBack reads it as one sentence; the icon is decoration.
 */
@Composable
public fun OfflineBanner(
    fetchedAt: Instant,
    modifier: Modifier = Modifier,
    timeZone: TimeZone = TimeZone.getDefault()
) {
    val context = LocalContext.current
    val locale = currentLocale()
    val format = remember(context, locale, timeZone) {
        DateFormat.getTimeFormat(context).apply { this.timeZone = timeZone }
    }
    OfflineNotice(stringResource(R.string.offline_banner, format.format(Date.from(fetchedAt))), modifier)
}

/** The design's offline `.notice` saying [text]; TalkBack reads it as one sentence and the icon is decoration. */
@Composable
public fun OfflineNotice(text: String, modifier: Modifier = Modifier) {
    val colors = StrideTheme.colors
    Row(
        modifier =
            modifier
                .fillMaxWidth()
                .background(colors.stDoingSoft, RoundedCornerShape(StrideRadius.lg))
                .padding(12.dp)
                .semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Icon(
            painter = painterResource(R.drawable.ic_offline),
            contentDescription = null,
            tint = colors.stDoing,
            modifier = Modifier.padding(top = 1.dp).size(textScaled(ICON))
        )
        Text(
            text = text,
            color = MaterialTheme.colorScheme.onSurface,
            style = MaterialTheme.typography.bodyMedium.wrapping(),
            modifier = Modifier.weight(1f)
        )
    }
}

private const val ICON = 20f
