package com.stridelikeaboss.feature.review

import androidx.compose.runtime.Immutable
import java.time.Instant

/**
 * What the Review screen shows of one task's review. A notice (a 409 from a
 * decision) disables both buttons, and so does an offline copy, since a
 * decision on a copy that may be out of date would be refused.
 */
@Immutable
internal data class ReviewUiState(
    val taskId: Int? = null,
    val review: ReviewContent? = null,
    val fetchedAt: Instant? = null,
    val online: Boolean = true,
    val lastLoadFailed: Boolean = false,
    val unavailable: Boolean = false,
    val notice: ReviewNotice? = null,
    val now: Instant = Instant.EPOCH,
    val actionsBuilt: Boolean = false
) {
    val isOffline: Boolean get() = !online || lastLoadFailed

    /** The fetch time the offline banner names, or null while the review shown is current. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { isOffline && review != null }

    /** Kept from the review shown, for the decision the next goal sends with them. */
    val reviewFingerprint: String? get() = review?.review?.reviewFingerprint

    val filesVersion: String? get() = review?.review?.filesVersion

    val decidable: Boolean
        get() = actionsBuilt && review != null && notice == null && !isOffline && !unavailable

    val canApprove: Boolean get() = decidable && review?.review?.approvableHere == true

    val canRequestChanges: Boolean get() = decidable

    val content: ReviewScreenContent
        get() = when {
            unavailable -> ReviewScreenContent.UNAVAILABLE
            review != null -> ReviewScreenContent.REVIEW
            isOffline -> ReviewScreenContent.NOTHING_SAVED
            else -> ReviewScreenContent.LOADING
        }

    /** Whether the decision bar sits under the list; at the [largest] sizes it scrolls after the files. */
    fun pinsBar(largest: Boolean): Boolean = content == ReviewScreenContent.REVIEW && !largest
}

/** What fills the screen under the top bar. */
internal enum class ReviewScreenContent {
    LOADING,

    /** Offline, with no copy of this review on the device. */
    NOTHING_SAVED,

    /** A 404: the review left the person's hands. */
    UNAVAILABLE,
    REVIEW
}
