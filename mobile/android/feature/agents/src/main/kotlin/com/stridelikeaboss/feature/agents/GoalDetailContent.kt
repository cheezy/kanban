package com.stridelikeaboss.feature.agents

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.GoalDetail
import com.stridelikeaboss.core.data.GoalTask
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.ProgressCounts
import com.stridelikeaboss.core.designsystem.component.StatusTone
import java.time.Instant

/**
 * The goal as the Goal screen draws it: the header, whose counts are the
 * server's and take in archived work, over the columns in the board's order.
 */
@Immutable
internal data class GoalDetailContent(
    val identifier: String,
    /** "G512 · Sales". */
    val place: AgentsText,
    val title: String,
    /** The agents whose avatars show beside [agents], the first [AVATARS] of them. */
    val avatars: List<String>,
    val agents: NameList?,
    val progress: ProgressCounts,
    val fraction: AgentsText,
    val partOf: AgentsText?,
    val groups: List<GoalGroupContent>
) {
    companion object {
        private const val AVATARS = 3

        fun of(goal: GoalDetail, now: Instant): GoalDetailContent {
            val progress = goal.counts.toProgress()
            return GoalDetailContent(
                identifier = goal.identifier,
                place = AgentsText(DesignR.string.review_parts, listOf(goal.identifier, goal.board)),
                title = goal.title,
                avatars = goal.agents.take(AVATARS),
                agents = NameList(goal.agents).takeIf { goal.agents.isNotEmpty() },
                progress = progress,
                fraction = progress.fraction(),
                partOf = goal.target?.let { target -> AgentsText(DesignR.string.goal_part_of, listOf(target)) },
                groups = BoardColumn.entries.map { column -> GoalGroupContent.of(goal, column, now) }
            )
        }
    }
}

/** One column of the goal's tasks. */
@Immutable
internal data class GoalGroupContent(
    val column: BoardColumn,
    val label: Int,
    val tone: StatusTone,
    val count: AgentsText,
    val rows: List<GoalRowContent>,
    /** "Nothing in Ready.", or null when the column has a task. */
    val empty: AgentsText?,
    /** "2 archived" under Done, or null. */
    val archived: AgentsText?
) {
    companion object {
        fun of(goal: GoalDetail, column: BoardColumn, now: Instant): GoalGroupContent {
            val label = AgentsText(column.label)
            val tasks = goal.tasks[column].orEmpty()
            return GoalGroupContent(
                column = column,
                label = column.label,
                tone = column.tone,
                count = AgentsText(resource = null, verbatim = tasks.size.toString()),
                rows = tasks.map { task -> GoalRowContent.of(task, column, goal.boardId, now) },
                empty = AgentsText(DesignR.string.boards_column_empty, listOf(label)).takeIf { tasks.isEmpty() },
                archived = goal.archivedDone.takeIf { count -> column == BoardColumn.DONE && count > 0 }
                    ?.let { count -> AgentsText.plural(DesignR.plurals.goal_archived_count, count, count) }
            )
        }
    }
}

/** One task's row, and the screen a tap [opens]. */
@Immutable
internal data class GoalRowContent(
    val id: Int,
    val identifier: String,
    val title: String,
    /** How long the task has been in its column: "9m". */
    val age: ColumnTime,
    /** What TalkBack reads of [age]: "In Doing for 9 minutes". */
    val ageReading: AgentsText,
    val agent: String?,
    val opens: GoalEffect
) {
    companion object {
        fun of(task: GoalTask, column: BoardColumn, boardId: Int, now: Instant): GoalRowContent {
            val age = ColumnTime(since = task.inColumnSince, now = now)
            val opensReview = column == BoardColumn.REVIEW && task.reviewable
            return GoalRowContent(
                id = task.id,
                identifier = task.identifier,
                title = task.title,
                age = age,
                ageReading = AgentsText(
                    DesignR.string.goal_task_in_column,
                    listOf(AgentsText(column.label), age.copy(spoken = true))
                ),
                agent = task.agent,
                opens = if (opensReview) GoalEffect.OpenReview(task.id) else GoalEffect.OpenTask(task.id, boardId)
            )
        }
    }
}

private val BoardColumn.label: Int
    get() = when (this) {
        BoardColumn.BACKLOG -> DesignR.string.boards_column_backlog
        BoardColumn.READY -> DesignR.string.boards_column_ready
        BoardColumn.DOING -> DesignR.string.boards_column_doing
        BoardColumn.REVIEW -> DesignR.string.boards_column_review
        BoardColumn.DONE -> DesignR.string.boards_column_done
    }

private val BoardColumn.tone: StatusTone
    get() = when (this) {
        BoardColumn.BACKLOG -> StatusTone.Backlog
        BoardColumn.READY -> StatusTone.Ready
        BoardColumn.DOING -> StatusTone.Doing
        BoardColumn.REVIEW -> StatusTone.Review
        BoardColumn.DONE -> StatusTone.Done
    }
