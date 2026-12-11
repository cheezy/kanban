package com.stridelikeaboss.core.designsystem.component

import android.text.format.DateFormat
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.stridelikeaboss.core.designsystem.R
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
    StrideNotice(text = text, icon = R.drawable.ic_offline, tone = StatusTone.Doing, modifier = modifier)
}
