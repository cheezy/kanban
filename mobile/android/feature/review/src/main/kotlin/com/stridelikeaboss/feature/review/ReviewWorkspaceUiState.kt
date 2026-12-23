package com.stridelikeaboss.feature.review

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.designsystem.R as DesignR

/**
 * What the tablet's workspace shows beside the queue: the [picked] review's
 * spec from [review] and its files from [diff], or [placeholder] while
 * nothing is picked. The decisions are the review screen's own state.
 */
@Immutable
internal data class ReviewWorkspaceUiState(
    val picked: Int? = null,
    val review: ReviewUiState = ReviewUiState(),
    val diff: DiffUiState = DiffUiState(),
    @param:StringRes val placeholder: Int = DesignR.string.review_workspace_pick
) {
    /** Whether a review fills the workspace, rather than its skeleton or a sentence. */
    val showsReview: Boolean get() = review.content == ReviewScreenContent.REVIEW

    /** Whether a file stands beside the spec: none does when the server stored no diff. */
    val showsFile: Boolean get() = showsReview && diff.screen == DiffScreenContent.FILES

    /** The path the spec's file list marks: rows and pages agree on it when an index has moved. */
    val shownPath: String? get() = diff.shownFile?.path.takeIf { showsFile }

    /** Whether the review's files are known: they show, or the server stored none of them. */
    val knowsFiles: Boolean
        get() = showsFile || (showsReview && review.review?.review?.files.orEmpty().none { file -> file.index != null })

    /**
     * The file that lies over the review once the window has no room for both,
     * as the phone shows it: the one the person chose. None does while
     * [deciding] in the Request changes sheet, or where the review has a
     * decision's answer to show.
     */
    fun fileOver(deciding: Boolean): Int? =
        diff.shownFile?.index.takeIf { showsFile && diff.chosen && !deciding && !review.hasAnswer }

    /** Whether the footer says Approve asks for a fingerprint or face: until anyone decides, where this device may approve. */
    val showsApprovalNote: Boolean get() = review.showsActions && !review.over && !review.approvesElsewhere

    /** The header and what a decision or a refusal says under it, in the as-built note's order. */
    val headBlocks: List<WorkspaceBlock>
        get() = buildList {
            if (review.offlineSince != null) add(WorkspaceBlock.OFFLINE)
            add(WorkspaceBlock.HEADER)
            if (review.notice != null) add(WorkspaceBlock.CONFLICT)
            if (review.largeChangeText != null) add(WorkspaceBlock.LARGE_CHANGE)
            if (review.problemText != null) add(WorkspaceBlock.PROBLEM)
            if (review.planRequired) add(WorkspaceBlock.PLAN)
            if (review.approved != null) add(WorkspaceBlock.APPROVED)
            if (review.changesRequested != null) add(WorkspaceBlock.CHANGES_REQUESTED)
        }

    /** The spec's sections, and the buttons after them where [layout] puts them last. */
    fun specBlocks(layout: ReviewWorkspaceLayout): List<WorkspaceBlock> = buildList {
        review.review?.specSections?.mapTo(this, WorkspaceBlock::of)
        if (layout == ReviewWorkspaceLayout.STACKED_BUTTONS_LAST && review.showsActions) add(WorkspaceBlock.ACTIONS)
    }

    /** How the workspace of [widthDp] lays out: beside each other only when a review shows and both columns fit. */
    fun layout(widthDp: Float, fontScale: Float): ReviewWorkspaceLayout = when {
        fontScale >= LARGEST_SCALE -> ReviewWorkspaceLayout.STACKED_BUTTONS_LAST
        showsReview && widthDp >= SIDE_BY_SIDE_DP -> ReviewWorkspaceLayout.SIDE_BY_SIDE
        else -> ReviewWorkspaceLayout.STACKED
    }

    /** This state while it shows [taskId]; the loading one when it still shows the review picked before. */
    fun forPick(taskId: Int?): ReviewWorkspaceUiState =
        if (picked == taskId) this else ReviewWorkspaceUiState(taskId, placeholder = placeholder)

    private companion object {
        const val SIDE_BY_SIDE_DP = 560f
    }
}

/** One block of the workspace, above the spec or in it. */
internal enum class WorkspaceBlock {
    OFFLINE,
    HEADER,
    CONFLICT,
    LARGE_CHANGE,
    PROBLEM,
    PLAN,
    APPROVED,
    CHANGES_REQUESTED,
    SUMMARY,
    CRITERIA,
    VERDICTS,
    CHECKS,
    FILES,
    ACTIONS;

    companion object {
        fun of(section: SpecSection): WorkspaceBlock = when (section) {
            SpecSection.SUMMARY -> SUMMARY
            SpecSection.CRITERIA -> CRITERIA
            SpecSection.VERDICTS -> VERDICTS
            SpecSection.CHECKS -> CHECKS
            SpecSection.FILES -> FILES
        }
    }
}

/** Where the spec, the file and the buttons sit. */
internal enum class ReviewWorkspaceLayout {
    SIDE_BY_SIDE,

    /** The spec above the file in one scroll, the buttons under the header: a tablet held upright. */
    STACKED,

    /** At the largest text sizes the buttons follow the spec, as they follow the files on a phone. */
    STACKED_BUTTONS_LAST;

    /** Whether the spec of a workspace of [widthDp] is narrower than a phone's: one tile to a row, a path on its own line. */
    fun narrowsSpec(widthDp: Float): Boolean = this == SIDE_BY_SIDE || widthDp < PHONE_DP

    /** Whether a check's result goes under its name, since the spec holds no line of both. */
    fun stacksChecks(widthDp: Float): Boolean = widthDp < if (this == SIDE_BY_SIDE) CHECKS_BESIDE_DP else PHONE_DP

    private companion object {
        const val PHONE_DP = 360f
        const val CHECKS_BESIDE_DP = 800f
    }
}
