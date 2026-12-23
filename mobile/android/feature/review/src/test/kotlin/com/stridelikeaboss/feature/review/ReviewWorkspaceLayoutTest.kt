package com.stridelikeaboss.feature.review

import com.stridelikeaboss.core.data.ReviewConflict
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Where the workspace puts the spec, the file, the buttons and what a decision says. */
class ReviewWorkspaceLayoutTest {
    private val picked = Workspaces.picked

    @Test
    fun `a workspace of 560 dp puts the spec beside the file`() {
        assertEquals(ReviewWorkspaceLayout.SIDE_BY_SIDE, picked.layout(560f, 1f))
    }

    @Test
    fun `a narrower workspace, as on a tablet held upright, puts the spec above the file`() {
        assertEquals(ReviewWorkspaceLayout.STACKED, picked.layout(559f, 1f))
    }

    @Test
    fun `text just under the largest sizes keeps the columns`() {
        assertEquals(ReviewWorkspaceLayout.SIDE_BY_SIDE, picked.layout(891f, 1.49f))
    }

    @Test
    fun `the largest text stacks the widest workspace, its buttons after the spec`() {
        assertEquals(ReviewWorkspaceLayout.STACKED_BUTTONS_LAST, picked.layout(891f, 1.5f))
    }

    @Test
    fun `a review on its way has no columns yet`() {
        val loading = ReviewWorkspaceUiState(picked = Reviews.TASK_ID)

        assertEquals(ReviewWorkspaceLayout.STACKED, loading.layout(891f, 1f))
    }

    @Test
    fun `a stacked spec as wide as a phone keeps two tiles to a row`() {
        assertFalse(ReviewWorkspaceLayout.STACKED.narrowsSpec(360f))
        assertFalse(ReviewWorkspaceLayout.STACKED.stacksChecks(360f))
    }

    @Test
    fun `a stacked spec narrower than a phone takes one column`() {
        assertTrue(ReviewWorkspaceLayout.STACKED.narrowsSpec(359f))
        assertTrue(ReviewWorkspaceLayout.STACKED.stacksChecks(359f))
    }

    @Test
    fun `beside the file the spec takes one tile to a row, and one line to a check once wide enough`() {
        assertTrue(ReviewWorkspaceLayout.SIDE_BY_SIDE.narrowsSpec(891f))
        assertTrue(ReviewWorkspaceLayout.SIDE_BY_SIDE.stacksChecks(799f))
        assertFalse(ReviewWorkspaceLayout.SIDE_BY_SIDE.stacksChecks(800f))
    }

    @Test
    fun `the spec reads summary, criteria, verdicts, checks and files, and the footer has the approval's note`() {
        assertEquals(SPEC, picked.specBlocks(ReviewWorkspaceLayout.SIDE_BY_SIDE))
        assertEquals(SPEC, picked.specBlocks(ReviewWorkspaceLayout.STACKED))
        assertTrue(picked.showsApprovalNote)
    }

    @Test
    fun `at the largest sizes the buttons follow the spec`() {
        assertEquals(SPEC + WorkspaceBlock.ACTIONS, picked.specBlocks(ReviewWorkspaceLayout.STACKED_BUTTONS_LAST))
    }

    @Test
    fun `once approved the biometric line and the buttons go`() {
        assertFalse(Workspaces.decided.showsApprovalNote)
        assertEquals(SPEC, Workspaces.decided.specBlocks(ReviewWorkspaceLayout.STACKED_BUTTONS_LAST))
        assertEquals(listOf(WorkspaceBlock.HEADER, WorkspaceBlock.APPROVED), Workspaces.decided.headBlocks)
    }

    @Test
    fun `once changes are requested the biometric line goes`() {
        val sent = picked.copy(review = picked.review.copy(changesRequested = ChangesRequestedNotice("W2701", null)))

        assertFalse(sent.showsApprovalNote)
        assertEquals(SPEC, sent.specBlocks(ReviewWorkspaceLayout.SIDE_BY_SIDE))
        assertEquals(listOf(WorkspaceBlock.HEADER, WorkspaceBlock.CHANGES_REQUESTED), sent.headBlocks)
    }

    @Test
    fun `where the server keeps Approve elsewhere the biometric line does not show`() {
        assertFalse(Workspaces.elsewhere.showsApprovalNote)
        assertEquals(SPEC, Workspaces.elsewhere.specBlocks(ReviewWorkspaceLayout.SIDE_BY_SIDE))
        assertEquals(listOf(WorkspaceBlock.HEADER, WorkspaceBlock.LARGE_CHANGE), Workspaces.elsewhere.headBlocks)
    }

    @Test
    fun `what a refusal says stands under the header in one order`() {
        val refused = picked.copy(
            review = picked.review.copy(
                online = false,
                notice = ReviewNotice(ReviewConflict.Resubmitted),
                problem = ApproveProblem.FAILED,
                planRequired = true
            )
        )

        assertEquals(
            listOf(
                WorkspaceBlock.OFFLINE,
                WorkspaceBlock.HEADER,
                WorkspaceBlock.CONFLICT,
                WorkspaceBlock.PROBLEM,
                WorkspaceBlock.PLAN
            ),
            refused.headBlocks
        )
    }

    @Test
    fun `the state of the review picked before reads as on its way for the new pick`() {
        val next = picked.forPick(2694)

        assertEquals(ReviewWorkspaceUiState(picked = 2694), next)
        assertEquals(picked, picked.forPick(Reviews.TASK_ID))
    }

    @Test
    fun `a chosen file lies over its review once the window folds`() {
        assertEquals(Diffs.heex.index, chosen.fileOver(deciding = false))
    }

    @Test
    fun `the first file, which nobody chose, does not`() {
        assertNull(picked.fileOver(deciding = false))
    }

    @Test
    fun `under the open Request changes sheet no file lies over the review`() {
        assertNull(chosen.fileOver(deciding = true))
    }

    @Test
    fun `an approval on its way keeps its review on top`() {
        assertNull(chosen.answered { review -> review.copy(approving = true) }.fileOver(deciding = false))
    }

    @Test
    fun `a decided review stays on top with its toast`() {
        val approved = ApprovedNotice(emptyList())

        assertNull(chosen.answered { review -> review.copy(approved = approved) }.fileOver(deciding = false))
    }

    @Test
    fun `a conflict stays on top`() {
        val notice = ReviewNotice(ReviewConflict.Resubmitted)

        assertNull(chosen.answered { review -> review.copy(notice = notice) }.fileOver(deciding = false))
    }

    @Test
    fun `a problem stays on top`() {
        val problem = ApproveProblem.FAILED

        assertNull(chosen.answered { review -> review.copy(problem = problem) }.fileOver(deciding = false))
    }

    @Test
    fun `the plan notice stays on top`() {
        assertNull(chosen.answered { review -> review.copy(planRequired = true) }.fileOver(deciding = false))
    }

    @Test
    fun `the files are known once they show, or once the review has none stored`() {
        val none = picked.copy(
            review = picked.review.copy(review = ReviewContent(Reviews.noDiffs)),
            diff = DiffUiState()
        )

        assertTrue(picked.knowsFiles)
        assertTrue(none.knowsFiles)
    }

    @Test
    fun `the files are not known while the review or its files are on their way`() {
        assertFalse(ReviewWorkspaceUiState(picked = Reviews.TASK_ID).knowsFiles)
        assertFalse(picked.copy(diff = DiffUiState()).knowsFiles)
    }

    private val chosen = picked.copy(diff = picked.diff.copy(chosen = true))

    private fun ReviewWorkspaceUiState.answered(change: (ReviewUiState) -> ReviewUiState) =
        copy(review = change(review))

    private companion object {
        val SPEC = listOf(
            WorkspaceBlock.SUMMARY,
            WorkspaceBlock.CRITERIA,
            WorkspaceBlock.VERDICTS,
            WorkspaceBlock.CHECKS,
            WorkspaceBlock.FILES
        )
    }
}
