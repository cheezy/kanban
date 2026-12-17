package com.stridelikeaboss.feature.agents

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.Target
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.ProgressCounts
import com.stridelikeaboss.core.designsystem.component.StatusTone
import com.stridelikeaboss.core.designsystem.component.TargetStatus

/** A pill a target row shows: its words and its colours. */
@Immutable
internal data class TargetPill(@param:StringRes val label: Int, val tone: StatusTone)

/**
 * One target on the Targets list, as its row shows it: the status the server
 * worked out, never one the app computes, and whether the row opens its
 * Target screen, which only a row the server lets the person open does.
 */
@Immutable
internal data class TargetRowContent(
    val id: Int,
    val name: String,
    /** The server's status, or null for a value this version does not know. */
    val status: TargetStatus?,
    val pills: List<TargetPill>,
    val dates: AgentsText,
    val counts: AgentsText,
    val progress: ProgressCounts,
    val opens: Boolean
) {
    companion object {
        /** A server from before `can_open` answers the detail only to the owner, so then only the owner's row opens. */
        fun of(target: Target): TargetRowContent {
            val status = TargetStatus.fromApi(target.status)
            return TargetRowContent(
                id = target.id,
                name = target.name,
                status = status,
                pills = listOfNotNull(statusPill(status), ARCHIVED.takeIf { target.archived }),
                dates = dates(target),
                counts = AgentsText(
                    DesignR.string.review_parts,
                    listOf(
                        AgentsText.plural(
                            DesignR.plurals.target_task_progress,
                            target.total,
                            target.completed,
                            target.total
                        ),
                        AgentsText.plural(DesignR.plurals.target_goal_count, target.goalCount, target.goalCount)
                    )
                ),
                progress = ProgressCounts(total = target.total, done = target.completed),
                opens = target.canOpen ?: target.owner
            )
        }

        /** A status this version does not know reads Unknown status in the backlog colours, never a guess. */
        private fun statusPill(status: TargetStatus?): TargetPill =
            status?.let { known -> TargetPill(known.label, known.tone) } ?: UNKNOWN

        private fun dates(target: Target): AgentsText {
            val due = CalendarDay(target.due)
            val estimate = target.estimate ?: return AgentsText(DesignR.string.targets_due, listOf(due))
            return AgentsText(DesignR.string.targets_due_estimate, listOf(due, CalendarDay(estimate)))
        }

        private val UNKNOWN = TargetPill(DesignR.string.targets_status_unknown, StatusTone.Backlog)
        private val ARCHIVED = TargetPill(DesignR.string.targets_archived, StatusTone.Backlog)
    }
}
