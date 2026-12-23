package com.stridelikeaboss.app

import com.stridelikeaboss.core.network.ShellSummary
import com.stridelikeaboss.feature.boards.TaskTarget
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The review picked in the workspace, which the phone's screens share as the review over the queue. */
class ReviewPanesTest {
    private val router = AppRouter { ShellSummary(name = "Alex Example", waiting = 4) }
    private val shell: ShellState get() = router.uiState.value

    @Test
    fun `a pick shows its review in place of the one picked before it`() {
        router.select(Destination.REVIEW)
        assertNull(shell.pickedReview)

        router.pickReview(FIRST)
        router.pickReview(SECOND)

        assertEquals(SECOND, shell.pickedReview)
        assertEquals(listOf(QUEUE, ShellRoute.Review(SECOND)), shell.stack)
    }

    @Test
    fun `a pick closes the file open over the review before it`() {
        router.select(Destination.REVIEW)
        router.pickReview(FIRST)
        router.openReviewFile(FIRST, 2)

        router.pickReview(SECOND)

        assertEquals(listOf(QUEUE, ShellRoute.Review(SECOND)), shell.stack)
    }

    @Test
    fun `the workspace shows over the queue, a picked review and its file, titled by itself`() {
        router.select(Destination.REVIEW)
        assertTrue(shell.showsReviewWorkspace)

        router.pickReview(FIRST)
        assertTrue(shell.showsReviewWorkspace)
        assertTrue(shell.titlesItself(besideRail = true))
        assertFalse(shell.titlesItself(besideRail = false))

        router.openReviewFile(FIRST, 2)
        assertTrue(shell.showsReviewWorkspace)
        assertEquals(FIRST, shell.pickedReview)
    }

    @Test
    fun `a task over the queue, and a review opened from Now, are no workspace`() {
        router.openReview(FIRST)
        assertFalse(shell.showsReviewWorkspace)

        router.select(Destination.REVIEW)
        router.push(ShellRoute.Task(TaskTarget(FIRST)), Destination.REVIEW)
        assertFalse(shell.showsReviewWorkspace)
        assertNull(shell.pickedReview)
    }

    @Test
    fun `back closes the picked review before it goes to Now`() {
        router.select(Destination.REVIEW)
        assertFalse(shell.backClosesReview)
        router.pickReview(FIRST)
        assertTrue(shell.backClosesReview)

        router.closeReview()

        assertEquals(listOf(QUEUE), shell.stack)
        assertEquals(Destination.REVIEW, shell.selected)
    }

    @Test
    fun `Next picks the next review, or leaves the queue alone when none waits`() {
        router.select(Destination.REVIEW)
        router.pickReview(FIRST)

        router.pickNextReview(FIRST, SECOND)
        assertEquals(SECOND, shell.pickedReview)

        router.pickNextReview(SECOND, null)
        assertNull(shell.pickedReview)
    }

    @Test
    fun `Next from a review no longer picked keeps the pick`() {
        router.select(Destination.REVIEW)
        router.pickReview(SECOND)

        router.pickNextReview(FIRST, null)

        assertEquals(SECOND, shell.pickedReview)
    }

    @Test
    fun `the pick stays while another destination shows`() {
        router.select(Destination.REVIEW)
        router.pickReview(FIRST)

        router.select(Destination.NOW)

        assertFalse(shell.showsReviewWorkspace)
        assertEquals(FIRST, shell.pickedReview)
    }

    @Test
    fun `New task covers a review until it closes`() {
        router.pickReview(FIRST)
        assertFalse(shell.coversReview)

        router.openNewTask()
        assertTrue(shell.coversReview)

        router.closeSheet()
        assertFalse(shell.coversReview)
    }

    @Test
    fun `Settings covers a review until it closes`() {
        router.pickReview(FIRST)

        router.openSettings()
        assertTrue(shell.coversReview)

        router.back()
        assertFalse(shell.coversReview)
    }

    @Test
    fun `a file picked in the workspace lies over its review`() {
        picked()

        router.showReviewFile(FIRST, 2)

        assertEquals(listOf(QUEUE, ShellRoute.Review(FIRST), ShellRoute.ReviewFile(FIRST, 2)), shell.stack)
    }

    @Test
    fun `another file picked takes its place`() {
        picked()
        router.showReviewFile(FIRST, 2)

        router.showReviewFile(FIRST, 3)

        assertEquals(listOf(QUEUE, ShellRoute.Review(FIRST), ShellRoute.ReviewFile(FIRST, 3)), shell.stack)
    }

    @Test
    fun `no file leaves the review on top`() {
        picked()
        router.showReviewFile(FIRST, 2)

        router.showReviewFile(FIRST, null)

        assertEquals(listOf(QUEUE, ShellRoute.Review(FIRST)), shell.stack)
    }

    @Test
    fun `a file of a review no longer picked changes nothing`() {
        picked()
        router.pickReview(SECOND)

        router.showReviewFile(FIRST, 2)

        assertEquals(listOf(QUEUE, ShellRoute.Review(SECOND)), shell.stack)
    }

    @Test
    fun `picking the picked review again keeps its file`() {
        picked()
        router.showReviewFile(FIRST, 2)

        router.pickReview(FIRST)

        assertEquals(listOf(QUEUE, ShellRoute.Review(FIRST), ShellRoute.ReviewFile(FIRST, 2)), shell.stack)
    }

    @Test
    fun `back from a folded file shows its review, then the queue`() {
        picked()
        router.showReviewFile(FIRST, 2)

        router.back()
        assertEquals(listOf(QUEUE, ShellRoute.Review(FIRST)), shell.stack)
        router.back()
        assertEquals(listOf(QUEUE), shell.stack)
    }

    private fun picked() {
        router.select(Destination.REVIEW)
        router.pickReview(FIRST)
    }

    private companion object {
        const val FIRST = 2701
        const val SECOND = 2694
        val QUEUE = ShellRoute.Home(Destination.REVIEW)
    }
}
