package com.stridelikeaboss.feature.review

import android.icu.text.RelativeDateTimeFormatter
import android.icu.util.ULocale
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.ReviewConflict
import com.stridelikeaboss.core.data.ReviewOutcome
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.time.Duration
import java.time.Instant
import java.util.Locale

/**
 * The notice a 409 puts over the review: who decided it and when, or that
 * the agent sent a new version, with Reload. A resubmitted review and an
 * edited task read alike, as the server sends both as not current.
 */
@Immutable
internal data class ReviewNotice(val conflict: ReviewConflict) {
    val title: ReviewText
        get() = when (conflict) {
            is ReviewConflict.AlreadyDecided -> ReviewText(DesignR.string.review_already_decided)
            ReviewConflict.Resubmitted -> ReviewText(DesignR.string.review_resubmitted)
        }

    val message: ReviewText
        get() = when (conflict) {
            is ReviewConflict.AlreadyDecided -> decidedBy(conflict)
            ReviewConflict.Resubmitted -> ReviewText(DesignR.string.review_resubmitted_hint)
        }

    /** Only a resubmitted review offers Reload; a decided one is over. */
    val reloads: Boolean get() = conflict == ReviewConflict.Resubmitted

    /** "2 minutes ago", or null when the server did not say when it was decided. */
    fun decidedText(now: Instant, locale: Locale): String? {
        val at = (conflict as? ReviewConflict.AlreadyDecided)?.at ?: return null
        val formatter = RelativeDateTimeFormatter.getInstance(ULocale.forLocale(locale))
        val minutes = Duration.between(at, now).toMinutes().coerceAtLeast(0)
        return when {
            minutes < 1 -> formatter.format(
                RelativeDateTimeFormatter.Direction.PLAIN,
                RelativeDateTimeFormatter.AbsoluteUnit.NOW
            )

            minutes < MINUTES_PER_HOUR -> ago(formatter, minutes, RelativeDateTimeFormatter.RelativeUnit.MINUTES)

            minutes < MINUTES_PER_DAY -> ago(
                formatter,
                minutes / MINUTES_PER_HOUR,
                RelativeDateTimeFormatter.RelativeUnit.HOURS
            )

            else -> ago(formatter, minutes / MINUTES_PER_DAY, RelativeDateTimeFormatter.RelativeUnit.DAYS)
        }
    }

    private companion object {
        const val MINUTES_PER_HOUR = 60L
        const val MINUTES_PER_DAY = 24 * MINUTES_PER_HOUR

        fun ago(
            formatter: RelativeDateTimeFormatter,
            amount: Long,
            unit: RelativeDateTimeFormatter.RelativeUnit
        ): String = formatter.format(amount.toDouble(), RelativeDateTimeFormatter.Direction.LAST, unit)

        fun decidedBy(conflict: ReviewConflict.AlreadyDecided): ReviewText {
            val name = conflict.by ?: return ReviewText(DesignR.string.review_decided_someone)
            val resource = when (conflict.decision) {
                ReviewOutcome.APPROVED -> DesignR.string.review_decided_approved
                ReviewOutcome.CHANGES_REQUESTED -> DesignR.string.review_decided_changes
                ReviewOutcome.OTHER, null -> DesignR.string.review_decided_other
            }
            return ReviewText(resource, listOf(name))
        }
    }
}
