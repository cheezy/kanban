package com.stridelikeaboss.feature.review

import androidx.compose.runtime.Immutable
import java.time.Instant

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
    val unavailable: Boolean = false,
    val notice: ReviewNotice? = null,
    val now: Instant = Instant.EPOCH,
    /** False until the Request changes flow is built, which keeps its button disabled. */
    val changesBuilt: Boolean = false,
    val approving: Boolean = false,
    val approved: ApprovedNotice? = null,
    val problem: ApproveProblem? = null,
    val planRequired: Boolean = false,
    /** The server answered too_large_for_phone, so the guard shows over whatever the reload brings. */
    val tooLarge: Boolean = false
) {
    val isOffline: Boolean get() = !online || lastLoadFailed

    /** The fetch time the offline banner names, or null while the review shown is current. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { isOffline && review != null }

    /** Kept from the review shown, for the decision the next goal sends with them. */
    val reviewFingerprint: String? get() = review?.review?.reviewFingerprint

    val filesVersion: String? get() = review?.review?.filesVersion

    val decidable: Boolean
        get() = review != null && notice == null && !isOffline && !unavailable && !approving && approved == null

    /** The large-change guard's size line, or null while a phone may approve the review shown. */
    val largeChangeText: ReviewText?
        get() = review?.review?.takeIf { shown -> tooLarge || !shown.approvableHere }?.size?.text()

    val canApprove: Boolean get() = decidable && largeChangeText == null

    val canRequestChanges: Boolean get() = changesBuilt && decidable

    val problemText: ReviewText? get() = problem?.text

    val content: ReviewScreenContent
        get() = when {
            unavailable -> ReviewScreenContent.UNAVAILABLE
            review != null -> ReviewScreenContent.REVIEW
            isOffline -> ReviewScreenContent.NOTHING_SAVED
            else -> ReviewScreenContent.LOADING
        }

    /** Whether the decision buttons show: once approved here the review is over. */
    val showsActions: Boolean get() = content == ReviewScreenContent.REVIEW && approved == null

    /** Whether the buttons say they wait for a connection: offline, the review shown is a saved copy. */
    val needsConnection: Boolean get() = showsActions && isOffline

    /** Whether the decision bar sits under the list; at the [largest] sizes it scrolls after the files. */
    fun pinsBar(largest: Boolean): Boolean = showsActions && !largest

    /** Whether the buttons follow the files instead, at the [largest] sizes. */
    fun inlinesActions(largest: Boolean): Boolean = showsActions && largest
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
