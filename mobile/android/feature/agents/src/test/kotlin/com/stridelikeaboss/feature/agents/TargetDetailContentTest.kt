package com.stridelikeaboss.feature.agents

import com.stridelikeaboss.core.data.AgentGoalCounts
import com.stridelikeaboss.core.data.StallReason
import com.stridelikeaboss.core.data.StalledAgent
import com.stridelikeaboss.core.data.TargetGoal
import com.stridelikeaboss.core.data.TargetRisk
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.ProgressCounts
import com.stridelikeaboss.core.designsystem.component.StatusTone
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TargetDetailContentTest {
    @Test
    fun `a slipped estimate alone shows the box with its sentence`() {
        val risk = content(risk = TargetRisk(TargetDetails.slip, emptyList())).risk

        assertEquals(
            TargetRiskContent(AgentsText(DesignR.string.target_risk_slip, listOf(ESTIMATE, DUE)), emptyList()),
            risk
        )
    }

    @Test
    fun `a risk that names no reason shows no box`() {
        assertNull(content(risk = TargetRisk(null, emptyList())).risk)
    }

    @Test
    fun `reasons on a target that is on track show no box`() {
        val onTrack = TargetDetails.atRisk.copy(target = TargetDetails.header.copy(status = "on_track"))

        assertNull(TargetDetailContent.of(onTrack).risk)
    }

    @Test
    fun `a stalled goal reads its identifier and title over its agents`() {
        val stalled = content(risk = TargetRisk(null, listOf(TargetDetails.stalledSeats))).risk?.stalled

        assertEquals(
            listOf(
                StalledGoalContent(
                    AgentsText(DesignR.string.review_parts, listOf("G512", "Organization seats")),
                    listOf(StalledAgentContent("Claude", listOf(STUCK)))
                )
            ),
            stalled
        )
    }

    @Test
    fun `an agent stuck and dormant shows both pills`() {
        val agent = StalledAgent("Codex", listOf(StallReason.STUCK, StallReason.DORMANT))

        assertEquals(
            listOf(STUCK, TargetPill(DesignR.string.agent_dormant, StatusTone.Review)),
            StalledAgentContent.of(agent).pills
        )
    }

    @Test
    fun `work done is the percent and the counts`() {
        assertEquals(
            AgentsText(
                DesignR.string.review_parts,
                listOf(TaskShare(15, 24), AgentsText.plural(DesignR.plurals.target_task_progress, 24, 15, 24))
            ),
            TargetDetailContent.of(TargetDetails.atRisk).workDone
        )
    }

    @Test
    fun `more tasks done than there are reads as every task done`() {
        val over = TargetDetails.atRisk.copy(target = TargetDetails.header.copy(completed = 30))

        assertEquals(TaskShare(24, 24), TargetDetailContent.of(over).workDone.args.first())
    }

    @Test
    fun `an estimate the server says slipped is marked`() {
        assertEquals(EstimatedFinish(ESTIMATE, slipped = true), content(TargetDetails.atRisk.risk).estimatedFinish)
    }

    @Test
    fun `a late estimate the server does not call slipped is not marked`() {
        assertEquals(EstimatedFinish(ESTIMATE, slipped = false), content(risk = null).estimatedFinish)
    }

    @Test
    fun `an at-risk target with no estimate shows its box and no finish`() {
        val detail = TargetDetails.atRisk.copy(
            target = TargetDetails.header.copy(estimate = null),
            risk = TargetRisk(null, listOf(TargetDetails.stalledSeats))
        )
        val content = TargetDetailContent.of(detail)

        assertNull(content.estimatedFinish)
        assertNull(content.risk?.slip)
        assertEquals(1, content.risk?.stalled?.size)
        assertEquals(AgentsText(DesignR.string.targets_due, listOf(DUE)), content.header.dates)
    }

    @Test
    fun `the goals heading counts the goals done`() {
        assertEquals(
            AgentsText.plural(DesignR.plurals.progress_done, 4, 2, 4),
            TargetDetailContent.of(TargetDetails.atRisk).goalsSummary
        )
    }

    @Test
    fun `the goals keep the server's order`() {
        assertEquals(
            listOf("G512", "G514", "G509", "G507"),
            TargetDetailContent.of(TargetDetails.atRisk).goals.map { goal -> goal.identifier }
        )
    }

    @Test
    fun `a goal shows its counts, its fraction and its board`() {
        val seats = TargetGoalContent.of(TargetDetails.seats)

        assertEquals(ProgressCounts(total = 9, done = 4, review = 1, doing = 2), seats.progress)
        assertNull(seats.pill)
        assertEquals(AgentsText.plural(DesignR.plurals.goal_progress_fraction, 9, 4, 9), seats.fraction)
        assertEquals("Sales", seats.board)
    }

    @Test
    fun `a blocked task shows in the goal's progress`() {
        val blocked = TargetDetails.seats.copy(
            counts = AgentGoalCounts(total = 9, completed = 4, doing = 2, review = 1, blocked = 1)
        )

        assertEquals(1, TargetGoalContent.of(blocked).progress.blocked)
    }

    @Test
    fun `a failed hook shows before done`() {
        val audit = TargetGoalContent.of(TargetDetails.audit)

        assertEquals(TargetPill(DesignR.string.goal_hook_failed, StatusTone.Blocked), audit.pill)
        assertNull(audit.fraction)
    }

    @Test
    fun `a completed goal shows Done in place of its fraction`() {
        val invites = TargetGoalContent.of(TargetDetails.invites)

        assertEquals(TargetPill(DesignR.string.goal_done, StatusTone.Done), invites.pill)
        assertNull(invites.fraction)
    }

    @Test
    fun `a goal notes what waits and what is in progress`() {
        val seats = TargetGoalContent.of(TargetDetails.seats)

        assertEquals(AgentsText(DesignR.string.review_parts, listOf(waiting(1), doing(2))), seats.note)
        assertEquals(waiting(1), seats.noteReading)
    }

    @Test
    fun `a goal with nothing in progress notes what waits alone`() {
        assertEquals(waiting(1), TargetGoalContent.of(TargetDetails.billing).note)
    }

    @Test
    fun `a goal with nothing waiting notes what is in progress, unread`() {
        val goal = TargetGoalContent.of(TargetDetails.seats.copy(waitingOnYou = 0))

        assertEquals(doing(2), goal.note)
        assertNull(goal.noteReading)
    }

    @Test
    fun `a goal with neither has no note`() {
        assertNull(note(TargetDetails.invites))
    }

    private fun content(risk: TargetRisk?): TargetDetailContent =
        TargetDetailContent.of(TargetDetails.atRisk.copy(risk = risk))

    private fun note(goal: TargetGoal): AgentsText? = TargetGoalContent.of(goal).note

    private fun waiting(count: Int) = AgentsText.plural(DesignR.plurals.goal_waiting_on_you, count, count)

    private fun doing(count: Int) = AgentsText.plural(DesignR.plurals.progress_in_progress, count, count)

    private companion object {
        val DUE = CalendarDay(LocalDate.of(2026, 12, 15))
        val ESTIMATE = CalendarDay(LocalDate.of(2026, 12, 22))
        val STUCK = TargetPill(DesignR.string.agent_stuck, StatusTone.Blocked)
    }
}
