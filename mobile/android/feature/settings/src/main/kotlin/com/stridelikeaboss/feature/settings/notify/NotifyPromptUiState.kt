package com.stridelikeaboss.feature.settings.notify

import androidx.annotation.StringRes
import com.stridelikeaboss.core.data.NotificationPreferences
import com.stridelikeaboss.core.data.NotifyMode
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.time.LocalTime

/** Where the person's Turn on is: they choose, Android asks them, or the choices are being saved. */
internal enum class NotifyStep { CHOOSING, ASKING, SAVING }

/**
 * Turn on notifications as it shows. A choice the person has not made follows
 * what the server holds, and the design's default until it has answered.
 */
internal data class NotifyPromptUiState(
    /** Shown only while the server holds no zone. */
    val deviceZone: String = "",
    val held: NotificationPreferences? = null,
    val pickedMode: NotifyMode? = null,
    val pickedQuietHours: Boolean? = null,
    val step: NotifyStep = NotifyStep.CHOOSING,
    val saveFailed: Boolean = false
) {
    val mode: NotifyMode get() = pickedMode ?: held?.mode ?: NotifyMode.DECISIONS

    val quietHoursOn: Boolean get() = pickedQuietHours ?: held?.quietHoursEnabled ?: true

    val quietHours: QuietHours
        get() = QuietHours(
            start = held?.quietStart ?: LocalTime.of(22, 0),
            end = held?.quietEnd ?: LocalTime.of(7, 0),
            zone = held?.timeZone ?: deviceZone
        )

    /** Whether a control answers: none does while Android asks or a save is on its way. */
    val canAnswer: Boolean get() = step == NotifyStep.CHOOSING

    val options: List<NotifyOption> get() = NotifyOption.all(chosen = mode)
}

/** One of the two answers to which events notify. */
internal data class NotifyOption(
    val mode: NotifyMode,
    @StringRes val title: Int,
    @StringRes val detail: Int,
    val chosen: Boolean
) {
    companion object {
        /** Both answers; a null [chosen] marks neither. */
        fun all(chosen: NotifyMode?): List<NotifyOption> = listOf(
            NotifyOption(
                mode = NotifyMode.DECISIONS,
                title = DesignR.string.notify_decisions,
                detail = DesignR.string.notify_decisions_detail,
                chosen = chosen == NotifyMode.DECISIONS
            ),
            NotifyOption(
                mode = NotifyMode.EVERY,
                title = DesignR.string.notify_every,
                detail = DesignR.string.notify_every_detail,
                chosen = chosen == NotifyMode.EVERY
            )
        )
    }
}

/** The quiet hours: clock times in [zone], an IANA name. */
internal data class QuietHours(val start: LocalTime, val end: LocalTime, val zone: String)

/** An example notification: a sentence about [identifier], and what it holds up when that shows. */
internal data class NotifySample(
    @StringRes val title: Int,
    val identifier: String,
    val holdsUp: Int? = null,
    val justNow: Boolean = false
) {
    companion object {
        /** The board's three, the newest first; their identifiers are examples and no task of the reader's. */
        val board: List<NotifySample> = listOf(
            NotifySample(DesignR.string.notify_sample_review, "W2701", holdsUp = 3, justNow = true),
            NotifySample(DesignR.string.notify_sample_claim, "W2702"),
            NotifySample(DesignR.string.notify_sample_hook, "G509")
        )
    }
}
