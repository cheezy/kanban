package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.StallReason
import com.stridelikeaboss.core.data.StalledAgent
import com.stridelikeaboss.core.data.StalledGoal
import com.stridelikeaboss.core.data.TargetDetail
import com.stridelikeaboss.core.data.TargetRisk
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.TargetStatus

/**
 * What the Target screen shows of one target: the header its Targets row
 * shows too, why it is at risk, its progress and its goals. The status and
 * the reasons are the server's, never worked out here.
 */
@Immutable
internal data class TargetDetailContent(
    val header: TargetRowContent,
    /** Null unless the target is at risk and the server says why. */
    val risk: TargetRiskContent?,
    val workDone: AgentsText,
    /** Null when the server cannot tell, as with no task done yet. */
    val estimatedFinish: EstimatedFinish?,
    /** "2 of 4 done", or null with no goal. */
    val goalsSummary: AgentsText?,
    val goals: List<TargetGoalContent>
) {
    companion object {
        fun of(detail: TargetDetail): TargetDetailContent {
            val header = TargetRowContent.of(detail.target)
            val progress = header.progress
            return TargetDetailContent(
                header = header,
                risk = detail.risk.takeIf { header.status == TargetStatus.AtRisk }?.let(TargetRiskContent::of),
                workDone = AgentsText(
                    DesignR.string.review_parts,
                    listOf(
                        TaskShare(progress.done, progress.total),
                        AgentsText.plural(
                            DesignR.plurals.target_task_progress,
                            progress.total,
                            progress.done,
                            progress.total
                        )
                    )
                ),
                estimatedFinish = detail.target.estimate?.let { estimate ->
                    EstimatedFinish(CalendarDay(estimate), slipped = detail.risk?.slip != null)
                },
                goalsSummary = detail.goals.takeIf { goals -> goals.isNotEmpty() }?.let { goals ->
                    val done = goals.count { goal -> goal.completed }
                    AgentsText.plural(DesignR.plurals.progress_done, goals.size, done, goals.size)
                },
                goals = detail.goals.map(TargetGoalContent::of)
            )
        }
    }
}

/** When the target would finish at the current pace; [slipped] when the server says that is past the target date. */
@Immutable
internal data class EstimatedFinish(val day: CalendarDay, val slipped: Boolean)

/** The Why it's at risk box: the slipped estimate's sentence and the goals agents stall, one of them at least. */
@Immutable
internal data class TargetRiskContent(val slip: AgentsText?, val stalled: List<StalledGoalContent>) {
    companion object {
        /** Null when [risk] names neither, so no empty box shows. */
        fun of(risk: TargetRisk): TargetRiskContent? {
            val slip = risk.slip?.let { slip ->
                AgentsText(
                    DesignR.string.target_risk_slip,
                    listOf(CalendarDay(slip.estimate), CalendarDay(slip.targetDate))
                )
            }
            if (slip == null && risk.stalled.isEmpty()) return null
            return TargetRiskContent(slip, risk.stalled.map(StalledGoalContent::of))
        }
    }
}

/** "G512 · Organization seats" and the agents that stall it. */
@Immutable
internal data class StalledGoalContent(val title: AgentsText, val agents: List<StalledAgentContent>) {
    companion object {
        fun of(goal: StalledGoal): StalledGoalContent = StalledGoalContent(
            title = AgentsText(DesignR.string.review_parts, listOf(goal.identifier, goal.title)),
            agents = goal.agents.map(StalledAgentContent::of)
        )
    }
}

/** An agent's name and a pill for each reason it stalls the goal. */
@Immutable
internal data class StalledAgentContent(val name: String, val pills: List<TargetPill>) {
    companion object {
        fun of(agent: StalledAgent): StalledAgentContent = StalledAgentContent(
            name = agent.name,
            pills = agent.reasons.map { reason ->
                when (reason) {
                    StallReason.STUCK -> TargetPill(DesignR.string.agent_stuck, StatusTone.Blocked)
                    StallReason.DORMANT -> TargetPill(DesignR.string.agent_dormant, StatusTone.Review)
                }
            }
        )
    }
}
