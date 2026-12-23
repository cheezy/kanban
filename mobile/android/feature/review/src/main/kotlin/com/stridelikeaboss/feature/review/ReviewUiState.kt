package com.stridelikeaboss.feature.review

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.ReviewConflict
import java.time.Instant
import java.time.OffsetDateTime

/**
 * What the Review screen shows of one task's review. A notice (a 409 from a
 * decision), an offline copy, an approval under way or done, and a change too
 * large for a phone each disable Approve, since the server would refuse it.
 */
@Immutable
internal data class ReviewUiState(
    val taskId: Int? = null,
    val review: ReviewContent? = null,
    val fetchedAt: Instant? = null,
    val online: Boolean = true,
    val lastLoadFailed: Boolean = false,
    // Whether the load a returned connection started is on its way: the copy shown is still the offline one.
    // lesson-ok: it only keeps isOffline true, and the offline review has its screenshots
    val reloading: Boolean = false,
    val unavailable: Boolean = false,
    val notice: ReviewNotice? = null,
    val now: Instant = Instant.EPOCH,
    val approving: Boolean = false,
    val approved: ApprovedNotice? = null,
    val changesRequested: ChangesRequestedNotice? = null,
    val problem: ApproveProblem? = null,
    val planRequired: Boolean = false,
    /** The review the server refused as too_large_for_phone; the guard stays on it, not on a resubmission. */
    val refused: RefusedReview? = null
) {
    val isOffline: Boolean get() = !online || lastLoadFailed || reloading

    /** The fetch time the offline banner names, or null while the review shown is current. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { isOffline && review != null }

    /** Kept from the review shown, which an approval names. */
    val reviewFingerprint: String? get() = review?.review?.reviewFingerprint

    /** Approved, or changes requested, here: the review is over for this screen. */
    val decided: Boolean get() = approved != null || changesRequested != null

    /** Decided, here or by someone else: the server drops the review and its files. */
    val over: Boolean get() = decided || notice?.conflict is ReviewConflict.AlreadyDecided

    /** Whether a decision is on its way, or its answer shows: what was decided, a conflict, a problem or the plan notice. */
    val hasAnswer: Boolean get() = approving || over || notice != null || problem != null || planRequired

    val decidable: Boolean
        get() = review != null && notice == null && !isOffline && !unavailable && !approving && !decided

    /** The large-change guard's size line, or null while a phone may approve the review shown. */
    val largeChangeText: ReviewText?
        get() = review?.review?.takeIf { shown ->
            !shown.approvableHere || refused == RefusedReview(shown.reviewRequestedAt)
        }?.size?.text()

    /** Whether Approve on tablet or web stands where Approve would: the guard shows. */
    val approvesElsewhere: Boolean get() = largeChangeText != null

    val canApprove: Boolean get() = decidable && !approvesElsewhere

    /** Whether Approve on tablet or web may open the review; offline too, as the browser may reach it. */
    val canOpenOnWeb: Boolean
        get() = approvesElsewhere && notice == null && !decided

    val canRequestChanges: Boolean get() = decidable

    /** What the Request changes sheet opens on, or null while its button is disabled. */
    val changesTarget: ChangesTarget? get() = review?.takeIf { canRequestChanges }?.changesTarget()

    val problemText: ReviewText? get() = problem?.text

    val content: ReviewScreenContent
        get() = when {
            unavailable -> ReviewScreenContent.UNAVAILABLE
            review != null -> ReviewScreenContent.REVIEW
            isOffline -> ReviewScreenContent.NOTHING_SAVED
            else -> ReviewScreenContent.LOADING
        }

    /** Whether the decision buttons show: once decided here the review is over. */
    val showsActions: Boolean get() = content == ReviewScreenContent.REVIEW && !decided

    /** Whether the buttons say they wait for a connection: offline, the review shown is a saved copy. */
    val needsConnection: Boolean get() = showsActions && isOffline

    /** Whether the decision bar sits under the list; at the [largest] sizes it scrolls after the files. */
    fun pinsBar(largest: Boolean): Boolean = showsActions && !largest

    /** Whether the buttons follow the files instead, at the [largest] sizes. */
    fun inlinesActions(largest: Boolean): Boolean = showsActions && largest
}

/** A review the server refused to approve here, by the time it was sent for review. */
internal data class RefusedReview(val requestedAt: OffsetDateTime?)

/** What fills the screen under the top bar. */
internal enum class ReviewScreenContent {
    LOADING,

    /** Offline, with no copy of this review on the device. */
    NOTHING_SAVED,

    /** A 404: the review left the person's hands. */
    UNAVAILABLE,
    REVIEW
}
