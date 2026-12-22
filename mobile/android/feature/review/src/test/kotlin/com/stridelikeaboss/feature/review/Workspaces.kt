package com.stridelikeaboss.feature.review

import com.stridelikeaboss.core.data.ReviewCriteria
import com.stridelikeaboss.core.data.ReviewCriterion
import com.stridelikeaboss.core.data.ReviewSection
import com.stridelikeaboss.core.data.ReviewSize
import com.stridelikeaboss.core.designsystem.R as DesignR

/** The workspace beside the rail, as the AndroidTabletReview board draws it. */
internal object Workspaces {
    val review = Reviews.seatCount.copy(
        criterionLines = listOf(
            ReviewCriterion("The org page shows the number of active members", "met"),
            ReviewCriterion("Suspended members are not counted", "met"),
            ReviewCriterion("An empty org shows 0, not a blank", "met"),
            ReviewCriterion("The label is translated in all seven languages", "met")
        )
    )

    /** A review with a criterion in each state, that the server lets nobody approve here. */
    private val judged = Reviews.large.copy(
        verdicts = Reviews.seatCount.verdicts.map { verdict ->
            if (verdict.section == ReviewSection.ACCEPTANCE_CRITERIA) verdict.copy(status = "failed") else verdict
        },
        criteria = ReviewCriteria(met = 1, count = 3),
        criterionLines = listOf(
            ReviewCriterion("The page shows the seats used and the seats left", "met"),
            ReviewCriterion("The count reads from the Organizations context", "not_met"),
            ReviewCriterion("A full organization says so", null)
        )
    )

    /** A change past a phone's limit that the server still lets a tablet approve: 14 files, 644 lines. */
    val large = review.copy(
        approvableHere = true,
        files = List(LARGE_FILES) { index -> Reviews.file(index, "lib/part_$index.ex", 46, 0, flagged = false) },
        size = ReviewSize(files = LARGE_FILES, filesUnknown = false, changedLines = 644)
    )

    val picked = ReviewWorkspaceUiState(
        picked = Reviews.TASK_ID,
        review = ReviewUiState(
            taskId = Reviews.TASK_ID,
            review = ReviewContent(review),
            fetchedAt = NOW,
            now = NOW
        ),
        diff = DiffUiState(
            taskId = Reviews.TASK_ID,
            files = review.files.sortedBy { file -> !file.flagged },
            filesVersion = Reviews.FILES_VERSION,
            pages = mapOf(Diffs.heex.index to DiffPage(DiffContent(Diffs.heex), NOW))
        )
    )

    val decided = picked.copy(
        review = picked.review.copy(approved = ApprovedNotice(listOf("W2702", "W2703")))
    )

    /** The server's approvable_here is false: the guard shows and Approve gives way to the web. */
    val elsewhere = picked.copy(review = picked.review.copy(review = ReviewContent(judged)))

    val empty = ReviewWorkspaceUiState(placeholder = DesignR.string.review_queue_empty)

    val queue = ReviewQueueUiState(
        rows = QueuedReviews.onTablet.map { review -> ReviewQueueRow.of(review, NOW) },
        fetchedAt = NOW,
        hasAnswer = true
    )

    val noActions = ReviewWorkspaceActions({}, {}, {}, {}, {}, {}, {}, {}, {}, {}, DiffActions({}, {}, {}))

    private const val LARGE_FILES = 14
}
