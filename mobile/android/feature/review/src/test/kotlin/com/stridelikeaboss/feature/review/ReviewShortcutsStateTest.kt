package com.stridelikeaboss.feature.review

import com.stridelikeaboss.core.data.ReviewConflict
import org.junit.Assert.assertEquals
import org.junit.Test

/** Which shortcuts each screen's state has on, and where J and K go from each place in the queue. */
class ReviewShortcutsStateTest {
    private val picked = Workspaces.picked
    private val phone = picked.review
    private val queue = Workspaces.queue

    @Test
    fun `in the middle of the queue J goes to the review below and K to the one above`() {
        assertEquals(LAST to FIRST, neighbours(MIDDLE))
    }

    @Test
    fun `J stops at the end of the queue`() {
        assertEquals(null to MIDDLE, neighbours(LAST))
    }

    @Test
    fun `K stops at the start of the queue`() {
        assertEquals(MIDDLE to null, neighbours(FIRST))
    }

    @Test
    fun `the only review in the queue has neither neighbour`() {
        val one = queue.copy(rows = queue.rows.take(1))

        assertEquals(null to null, one.below(FIRST) to one.above(FIRST))
    }

    @Test
    fun `an empty queue has neither neighbour`() {
        val none = queue.copy(rows = emptyList())

        assertEquals(null to null, none.below(FIRST) to none.above(FIRST))
    }

    @Test
    fun `with nothing picked J picks the first review and K does nothing`() {
        assertEquals(FIRST to null, neighbours(null))
    }

    @Test
    fun `from a review the queue no longer holds J goes to the first and K does nothing`() {
        assertEquals(FIRST to null, neighbours(GONE))
    }

    @Test
    fun `beside the queue all five are on for a review between two others`() {
        assertEquals(ReviewShortcut.entries, on(picked.copy(picked = MIDDLE).shortcuts(queue, blocked = false)))
    }

    @Test
    fun `under a sheet all are off beside the queue`() {
        assertEquals(NONE, on(picked.copy(picked = MIDDLE).shortcuts(queue, blocked = true)))
    }

    @Test
    fun `under a sheet all are off on the phone's review`() {
        assertEquals(NONE, on(phone.shortcuts(FIRST, queue, blocked = true)))
    }

    @Test
    fun `under a sheet F is off on the file screen`() {
        assertEquals(NONE, on(picked.diff.shortcuts(blocked = true)))
    }

    @Test
    fun `where this device may not approve A is off and R stays on`() {
        assertEquals(
            listOf(ReviewShortcut.NEXT, ReviewShortcut.NEXT_FILE, ReviewShortcut.REQUEST_CHANGES),
            on(Workspaces.elsewhere.shortcuts(queue, blocked = false))
        )
    }

    @Test
    fun `offline neither decision is on, and J and F still are`() {
        assertEquals(LOOKS, on(reviewing { copy(online = false) }))
    }

    @Test
    fun `once approved neither decision is on again`() {
        assertEquals(
            emptyList<ReviewShortcut>(),
            on(Workspaces.decided.shortcuts(queue, blocked = false)).filter(DECISIONS::contains)
        )
    }

    @Test
    fun `a review someone else decided takes neither decision`() {
        val decided = reviewing { copy(notice = ReviewNotice(ReviewConflict.AlreadyDecided("Ana", null, null))) }

        assertEquals(emptyList<ReviewShortcut>(), on(decided).filter(DECISIONS::contains))
    }

    @Test
    fun `while an approval is on its way nothing leaves the review`() {
        val approving = picked.copy(picked = MIDDLE, review = picked.review.copy(approving = true))

        assertEquals(listOf(ReviewShortcut.NEXT_FILE), on(approving.shortcuts(queue, blocked = false)))
    }

    @Test
    fun `F is off while the review is still on its way`() {
        val loading = picked.copy(review = ReviewUiState())

        assertEquals(listOf(ReviewShortcut.NEXT), on(loading.shortcuts(queue, blocked = false)))
    }

    @Test
    fun `with nothing picked only J is on`() {
        assertEquals(listOf(ReviewShortcut.NEXT), on(ReviewWorkspaceUiState().shortcuts(queue, blocked = false)))
    }

    @Test
    fun `F is off for a review with one file`() {
        val one = picked.copy(diff = picked.diff.copy(files = picked.diff.files.take(1)))

        assertEquals(
            emptyList<ReviewShortcut>(),
            on(one.shortcuts(queue, false)).filter(ReviewShortcut.NEXT_FILE::equals)
        )
    }

    @Test
    fun `on the phone's review F is off, which has no file to turn`() {
        assertEquals(listOf(ReviewShortcut.NEXT) + DECISIONS, on(phone.shortcuts(FIRST, queue, blocked = false)))
    }

    @Test
    fun `a phone's screen whose state moved on to another review has none`() {
        assertEquals(NONE, on(phone.shortcuts(MIDDLE, queue, blocked = false)))
    }

    @Test
    fun `the file screen has F alone`() {
        assertEquals(listOf(ReviewShortcut.NEXT_FILE), on(picked.diff.shortcuts(blocked = false)))
    }

    @Test
    fun `the file screen's F is off with one file`() {
        assertEquals(NONE, on(picked.diff.copy(files = picked.diff.files.take(1)).shortcuts(blocked = false)))
    }

    @Test
    fun `the file screen's F is off once the review is gone`() {
        assertEquals(NONE, on(picked.diff.copy(reviewGone = true).shortcuts(blocked = false)))
    }

    private fun neighbours(taskId: Int?): Pair<Int?, Int?> = queue.below(taskId) to queue.above(taskId)

    private fun reviewing(change: ReviewUiState.() -> ReviewUiState): ReviewShortcuts =
        picked.copy(review = picked.review.change()).shortcuts(queue, blocked = false)

    private fun on(shortcuts: ReviewShortcuts): List<ReviewShortcut> = ReviewShortcut.entries.filter(shortcuts::isOn)

    private companion object {
        const val FIRST = 2701
        const val MIDDLE = 2694
        const val LAST = 2690
        const val GONE = 1
        val NONE = emptyList<ReviewShortcut>()
        val LOOKS = listOf(ReviewShortcut.NEXT, ReviewShortcut.NEXT_FILE)
        val DECISIONS = listOf(ReviewShortcut.APPROVE, ReviewShortcut.REQUEST_CHANGES)
    }
}
