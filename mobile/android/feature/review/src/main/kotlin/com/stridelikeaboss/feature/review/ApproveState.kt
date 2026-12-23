package com.stridelikeaboss.feature.review

import android.icu.text.ListFormatter
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.ReviewSize
import com.stridelikeaboss.core.designsystem.R as DesignR
import java.util.Locale

/** Why an approval did not go through, which the screen says over the review until the next tap. */
internal enum class ApproveProblem(val message: Int) {
    EXPIRED(DesignR.string.review_approve_expired),
    REFUSED(DesignR.string.review_approve_refused),
    NOT_ALLOWED(DesignR.string.now_not_allowed),
    RATE_LIMITED(DesignR.string.review_approve_rate_limited),
    FAILED(DesignR.string.now_action_failed),
    SCREEN_LOCK_NOT_SET(DesignR.string.sign_in_screen_lock_required),
    BIOMETRIC_NOT_SET(DesignR.string.sign_in_biometric_required),
    LOCKED_OUT(DesignR.string.review_approve_locked_out);

    val text: ReviewText get() = ReviewText(message)
}

/** The Approved toast: the tasks the approval lets start, by identifier, from the review approved. */
@Immutable
internal data class ApprovedNotice(val canStart: List<String>) {
    /** "Approved. W2702, W2703, and W2710 can start.", or "Approved." when nothing waited on it. */
    fun text(locale: Locale): ReviewText {
        if (canStart.isEmpty()) return ReviewText(DesignR.string.review_approved)
        val names = ListFormatter.getInstance(locale).format(canStart)
        return ReviewText(DesignR.string.review_approved_can_start, listOf(names))
    }
}

/**
 * The AndroidLarge guard's size line, "14 files and 652 changed lines", with
 * the lines alone when files are uncounted and the files alone when no line
 * was counted, as for a diff the server could not read.
 */
internal fun ReviewSize.text(): ReviewText {
    val lines = ReviewText(DesignR.plurals.review_large_lines, listOf(changedLines), changedLines)
    if (filesUnknown) return lines
    val counted = ReviewText(DesignR.plurals.review_queue_files, listOf(files), files)
    if (changedLines == 0) return counted
    return ReviewText(DesignR.string.review_large_size, listOf(counted, lines))
}
