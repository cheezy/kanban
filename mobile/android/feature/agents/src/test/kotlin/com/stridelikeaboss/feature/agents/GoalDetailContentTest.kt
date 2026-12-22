package com.stridelikeaboss.feature.agents

import com.stridelikeaboss.core.data.AgentGoalCounts
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.GoalDetail
import com.stridelikeaboss.core.data.GoalTask
import com.stridelikeaboss.core.data.TargetGoal
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.ProgressCounts
import com.stridelikeaboss.core.designsystem.component.StatusTone
import java.time.Duration
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class GoalDetailContentTest {
    @Test
    fun `the header reads the goal, its board and its title`() {
        val goal = content(GoalDetails.seats)

        assertEquals("G512", goal.identifier)
        assertEquals(AgentsText(DesignR.string.review_parts, listOf("G512", "Sales")), goal.place)
        assertEquals("Organization seats", goal.title)
    }

    @Test
    fun `the header counts are the server's, archived work too`() {
        val goal = content(GoalDetails.seats)

        assertEquals(ProgressCounts(total = 9, done = 4, review = 1, doing = 2, blocked = 0), goal.progress)
        assertEquals(AgentsText.plural(DesignR.plurals.goal_progress_fraction, 9, 4, 9), goal.fraction)
    }

    @Test
    fun `the header counts match the target row of the same goal`() {
        val row = TargetGoal(
            id = 512,
            identifier = "G512",
            title = "Organization seats",
            board = "Sales",
            completed = false,
            counts = GoalDetails.seats.counts,
            waitingOnYou = 1,
            hookFailed = false
        )

        assertEquals(TargetGoalContent.of(row).progress, content(GoalDetails.seats).progress)
        assertEquals(TargetGoalContent.of(row).fraction, content(GoalDetails.seats).fraction)
    }

    @Test
    fun `a goal whose tasks are all archived still counts them done`() {
        val goal = content(GoalDetails.archivedTasks)

        assertEquals(ProgressCounts(total = 2, done = 2, review = 0, doing = 0, blocked = 0), goal.progress)
        assertEquals(emptyList<GoalRowContent>(), goal.groups.flatMap { group -> group.rows })
    }

    @Test
    fun `a blocked count reaches the bar`() {
        val counts = AgentGoalCounts(total = 3, completed = 0, doing = 1, review = 0, blocked = 2)

        assertEquals(2, content(GoalDetails.seats.copy(counts = counts)).progress.blocked)
    }

    @Test
    fun `the first three agents show their avatars and the sentence names them all`() {
        val names = listOf("Claude", "Codex", "Cursor", "Devin")
        val goal = content(GoalDetails.seats.copy(agents = names))

        assertEquals(listOf("Claude", "Codex", "Cursor"), goal.avatars)
        assertEquals(NameList(names), goal.agents)
    }

    @Test
    fun `a goal no agent worked on names none`() {
        val goal = content(GoalDetails.empty)

        assertEquals(emptyList<String>(), goal.avatars)
        assertNull(goal.agents)
    }

    @Test
    fun `a goal in a target says so by the target's name`() {
        assertEquals(
            AgentsText(DesignR.string.goal_part_of, listOf("Q4 Organizations launch")),
            content(GoalDetails.seats).partOf
        )
    }

    @Test
    fun `a goal in no target says nothing of one`() {
        assertNull(content(GoalDetails.seats.copy(target = null)).partOf)
    }

    @Test
    fun `the groups follow the board's columns with their names and tones`() {
        assertEquals(
            listOf(
                DesignR.string.boards_column_backlog to StatusTone.Backlog,
                DesignR.string.boards_column_ready to StatusTone.Ready,
                DesignR.string.boards_column_doing to StatusTone.Doing,
                DesignR.string.boards_column_review to StatusTone.Review,
                DesignR.string.boards_column_done to StatusTone.Done
            ),
            content(GoalDetails.seats).groups.map { group -> group.label to group.tone }
        )
    }

    @Test
    fun `a group keeps the server's order of its tasks and counts them`() {
        val group = content(GoalDetails.seats).group(BoardColumn.DOING)

        assertEquals(listOf(2611, 2610), group.rows.map { row -> row.id })
        assertEquals("2", group.count.verbatim)
        assertNull(group.empty)
    }

    @Test
    fun `the archived count is no row and is not counted under Done`() {
        val group = content(GoalDetails.seats).group(BoardColumn.DONE)

        assertEquals("2", group.count.verbatim)
        assertEquals(AgentsText.plural(DesignR.plurals.goal_archived_count, 2, 2), group.archived)
    }

    @Test
    fun `the archived line stays under Done alone`() {
        val others = content(GoalDetails.seats).groups.filter { group -> group.column != BoardColumn.DONE }

        assertEquals(listOf(null, null, null, null), others.map { group -> group.archived })
    }

    @Test
    fun `nothing archived shows no line`() {
        assertNull(content(GoalDetails.seats.copy(archivedDone = 0)).group(BoardColumn.DONE).archived)
    }

    @Test
    fun `a Done column with only archived tasks says both that it is empty and what was archived`() {
        val group = content(GoalDetails.archivedTasks).group(BoardColumn.DONE)

        assertEquals(nothingIn(DesignR.string.boards_column_done), group.empty)
        assertEquals(AgentsText.plural(DesignR.plurals.goal_archived_count, 2, 2), group.archived)
    }

    @Test
    fun `a column the server left out reads as empty`() {
        val tasks = GoalDetails.seats.tasks - BoardColumn.READY
        val group = content(GoalDetails.seats.copy(tasks = tasks)).group(BoardColumn.READY)

        assertEquals(nothingIn(DesignR.string.boards_column_ready), group.empty)
        assertEquals("0", group.count.verbatim)
    }

    @Test
    fun `a row's time runs from in_column_since to now`() {
        val row = row(GoalDetails.doing, BoardColumn.DOING)

        val age = ColumnTime(since = NOW.minus(Duration.ofMinutes(9)), now = NOW)
        assertEquals(age, row.age)
        assertEquals(
            AgentsText(
                DesignR.string.goal_task_in_column,
                listOf(AgentsText(DesignR.string.boards_column_doing), age.copy(spoken = true))
            ),
            row.ageReading
        )
    }

    @Test
    fun `a reviewable task outside Review opens read-only`() {
        val row = row(GoalDetails.review, BoardColumn.DOING)

        assertEquals(GoalEffect.OpenTask(taskId = 2608, boardId = 7), row.opens)
    }

    @Test
    fun `a Review task the person may not decide opens read-only`() {
        val row = row(GoalDetails.review.copy(reviewable = false), BoardColumn.REVIEW)

        assertEquals(GoalEffect.OpenTask(taskId = 2608, boardId = 7), row.opens)
    }

    @Test
    fun `a Review task the person may decide opens the review`() {
        assertEquals(GoalEffect.OpenReview(2608), row(GoalDetails.review, BoardColumn.REVIEW).opens)
    }

    @Test
    fun `a task with no agent names none`() {
        assertNull(row(GoalDetails.doing.copy(agent = null), BoardColumn.DOING).agent)
    }

    private fun content(goal: GoalDetail): GoalDetailContent = GoalDetailContent.of(goal, NOW)

    private fun GoalDetailContent.group(column: BoardColumn): GoalGroupContent =
        groups.single { group -> group.column == column }

    private fun row(task: GoalTask, column: BoardColumn): GoalRowContent =
        content(GoalDetails.seats.copy(tasks = mapOf(column to listOf(task)))).group(column).rows.single()

    private fun nothingIn(column: Int): AgentsText =
        AgentsText(DesignR.string.boards_column_empty, listOf(AgentsText(column)))

    private companion object {
        val NOW: Instant = GoalDetails.fetchedAt
    }
}
