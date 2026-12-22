package com.stridelikeaboss.feature.agents

import com.stridelikeaboss.core.designsystem.R as DesignR
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What a goal's row on the Goals list says of it. */
class ListedGoalContentTest {
    @Test
    fun `a target's name shows as the server sent it`() {
        val row = ListedGoalContent.of(Goals.seats.copy(target = "%1\$s & <b>Q1</b>"))

        assertEquals("%1\$s & <b>Q1</b>", row.target.verbatim)
        assertTrue(row.hasTarget)
    }

    @Test
    fun `a goal with no target says No target`() {
        val row = ListedGoalContent.of(Goals.docs)

        assertEquals(DesignR.string.goals_no_target, row.target.resource)
        assertFalse(row.hasTarget)
    }

    @Test
    fun `an open goal shows its fraction and no pill`() {
        val row = ListedGoalContent.of(Goals.seats)

        assertNull(row.pill)
        assertEquals(listOf(4, 9), listOf(row.progress.done, row.progress.total))
        assertEquals(row.progress.fraction(), row.fraction)
    }

    @Test
    fun `a done goal says Done in place of its fraction`() {
        val row = ListedGoalContent.of(Goals.invites)

        assertEquals(DesignR.string.goal_done, row.pill?.label)
        assertNull(row.fraction)
    }

    @Test
    fun `a done goal whose hook failed says Hook failed`() {
        val row = ListedGoalContent.of(Goals.invites.copy(hookFailed = true))

        assertEquals(DesignR.string.goal_hook_failed, row.pill?.label)
    }

    @Test
    fun `a goal with nothing waiting or in progress has no note`() {
        val row = ListedGoalContent.of(Goals.docs)

        assertNull(row.note)
        assertNull(row.noteReading)
    }

    @Test
    fun `only the tasks waiting on the person are read of a note`() {
        val row = ListedGoalContent.of(Goals.seats)

        assertEquals(DesignR.string.review_parts, row.note?.resource)
        assertEquals(DesignR.plurals.goal_waiting_on_you, row.noteReading?.resource)
    }

    @Test
    fun `tasks in progress alone show and are left to the bar to read`() {
        val row = ListedGoalContent.of(Goals.seats.copy(waitingOnYou = 0))

        assertEquals(DesignR.plurals.progress_in_progress, row.note?.resource)
        assertNull(row.noteReading)
    }
}
