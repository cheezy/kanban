package com.stridelikeaboss.feature.review

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.OfflineBanner
import com.stridelikeaboss.core.designsystem.component.wrapping
import java.util.TimeZone

/** What the blocks of a review need beside the review itself; [onOpenFile] is a tap of a file's row. */
internal class WorkspaceBlockScope(
    val state: ReviewWorkspaceUiState,
    val layout: ReviewWorkspaceLayout,
    val largest: Boolean,
    val timeZone: TimeZone,
    val actions: ReviewWorkspaceActions,
    val onOpenFile: (ReviewFileRow) -> Unit = actions.onOpenFile
) {
    val besideFile: Boolean get() = layout == ReviewWorkspaceLayout.SIDE_BY_SIDE
    val stacksHeader: Boolean get() = layout == ReviewWorkspaceLayout.STACKED && state.review.showsActions
    val besideHeader: Boolean get() = besideFile && state.review.showsActions

    fun opening(onOpenFile: (ReviewFileRow) -> Unit): WorkspaceBlockScope =
        WorkspaceBlockScope(state, layout, largest, timeZone, actions, onOpenFile)
}

/** One [block] of [review], drawn with the review screen's own parts; [width] is the workspace's. */
@Composable
internal fun WorkspaceBlockContent(
    block: WorkspaceBlock,
    review: ReviewContent,
    scope: WorkspaceBlockScope,
    width: Dp
) {
    val state = scope.state.review
    val actions = scope.actions
    val narrow = scope.layout.narrowsSpec(width.value)
    when (block) {
        WorkspaceBlock.OFFLINE -> state.offlineSince?.let { since ->
            OfflineBanner(fetchedAt = since, timeZone = scope.timeZone)
        }

        WorkspaceBlock.HEADER -> WorkspaceHeader(review, scope, width)

        WorkspaceBlock.CONFLICT -> state.notice?.let { notice -> Conflict(notice, state, actions.onReload) }

        WorkspaceBlock.LARGE_CHANGE -> state.largeChangeText?.let { size -> LargeChangeNotice(size) }

        WorkspaceBlock.PROBLEM -> state.problemText?.let { problem ->
            ApproveProblemNotice(problem, actions.onDismissProblem)
        }

        WorkspaceBlock.PLAN -> PlanNotice(actions.onSeePlans, actions.onDismissPlan)

        WorkspaceBlock.APPROVED -> state.approved?.let { approved ->
            ApprovedToast(approved, actions.onNext, elevation = 0.dp)
        }

        WorkspaceBlock.CHANGES_REQUESTED -> state.changesRequested?.let { sent ->
            ChangesRequestedToast(sent, actions.onNext, elevation = 0.dp)
        }

        WorkspaceBlock.SUMMARY -> SummarySection(review)

        WorkspaceBlock.CRITERIA -> CriteriaSection(review, scope.largest)

        WorkspaceBlock.VERDICTS -> VerdictsSection(review, scope.largest, narrow || scope.largest)

        WorkspaceBlock.CHECKS -> ChecksSection(review, scope.largest || scope.layout.stacksChecks(width.value))

        WorkspaceBlock.FILES ->
            FilesSection(review, scope.largest, scope.onOpenFile, narrow, scope.state.shownPath)

        WorkspaceBlock.APPROVAL_NOTE -> ApprovalNote()

        WorkspaceBlock.ACTIONS -> InlineActions(state, actions.onDecide, actions.onOpenOnWeb)
    }
}

/** The review screen's header with the decision buttons at its end, or under it in the narrow workspace. */
@Composable
private fun WorkspaceHeader(review: ReviewContent, scope: WorkspaceBlockScope, width: Dp) {
    val state = scope.state.review
    val actions = scope.actions
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            ReviewHeader(review, Modifier.weight(1f))
            if (scope.besideHeader) {
                HeaderActions(state, actions.onDecide, actions.onOpenOnWeb, Modifier.widthIn(max = width / 2))
            }
        }
        if (scope.stacksHeader) {
            HeaderActions(state, actions.onDecide, actions.onOpenOnWeb, Modifier.fillMaxWidth())
        }
    }
}

/** The board's bio note, at the spec's end: Approve still asks for a fingerprint or face check. */
@Composable
private fun ApprovalNote() {
    Text(
        text = stringResource(DesignR.string.review_approve_biometric_android),
        style = StrideTextStyles.footnote.wrapping(),
        color = StrideTheme.colors.ink3,
        modifier = Modifier.testTag(ReviewWorkspaceTags.APPROVAL_NOTE)
    )
}
