package com.stridelikeaboss.app

import com.stridelikeaboss.feature.boards.TaskTarget
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which screens of the Agents stack each status column shows. */
class StatusPanesTest {
    @Test
    fun `the board alone picks nothing and has nothing to go back to`() {
        val panes = panes()

        assertEquals(listOf(HOME), panes.list.stack)
        assertNull(panes.detail)
        assertNull(panes.task)
        assertFalse(panes.goBack)
    }

    @Test
    fun `a target opened from the board is the detail, with no way back in its bar`() {
        val panes = panes(TARGET)

        assertEquals(listOf(TARGET), panes.detailRoutes)
        assertFalse(panes.detailGoesBack)
        assertTrue(panes.goBack)
    }

    @Test
    fun `a goal opened from the target stays in the detail, which goes back to the target`() {
        val panes = panes(TARGET, GOAL)

        assertEquals(listOf(TARGET, GOAL), panes.detailRoutes)
        assertTrue(panes.detailGoesBack)
    }

    @Test
    fun `a task on top is the extra pane, over the detail it was opened from`() {
        val panes = panes(TARGET, GOAL, TASK)

        assertEquals(TASK, panes.task?.stack?.last())
        assertEquals(listOf(TARGET, GOAL), panes.detailRoutes)
        assertEquals(listOf(HOME), panes.list.stack)
    }

    @Test
    fun `a task opened on the board alone is the extra pane with nothing picked`() {
        val panes = panes(TASK)

        assertEquals(TASK, panes.task?.stack?.last())
        assertNull(panes.detail)
        assertTrue(panes.goBack)
    }

    @Test
    fun `a goal's review fills the window, so a resize never closes it`() {
        assertNull(shell(GOAL, ShellRoute.Review(TASK_ID)).statusPanes)
    }

    @Test
    fun `a file of a goal's review fills the window`() {
        assertNull(shell(GOAL, ShellRoute.Review(TASK_ID), ShellRoute.ReviewFile(TASK_ID, 0)).statusPanes)
    }

    @Test
    fun `another destination has no columns`() {
        assertNull(shell(TARGET).copy(selected = Destination.BOARDS).statusPanes)
    }

    private fun panes(vararg over: ShellRoute): StatusPanes = requireNotNull(shell(*over).statusPanes)

    private fun shell(vararg over: ShellRoute): ShellState = ShellState(
        selected = Destination.AGENTS,
        stacks = ShellState.ROOTS + (Destination.AGENTS to listOf(HOME) + over)
    )

    private companion object {
        const val TASK_ID = 2701
        val HOME = ShellRoute.Home(Destination.AGENTS)
        val TARGET = ShellRoute.Target(31)
        val GOAL = ShellRoute.Goal(512)
        val TASK = ShellRoute.Task(TaskTarget(TASK_ID))
    }
}
