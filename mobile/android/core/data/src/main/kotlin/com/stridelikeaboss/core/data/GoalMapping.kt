package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.MeGoal
import com.stridelikeaboss.core.network.generated.models.MeGoalDetailResponse
import com.stridelikeaboss.core.network.generated.models.MeGoalListResponse
import com.stridelikeaboss.core.network.generated.models.MeGoalTask
import com.stridelikeaboss.core.network.generated.models.MeGoalTaskGroup

/** One goal with its tasks in the server's order; public for a debug build's stub, which maps the same fixtures. */
public fun MeGoalDetailResponse.toGoalDetail(): GoalDetail {
    val goal = data.goal
    return GoalDetail(
        id = goal.id,
        identifier = goal.identifier,
        title = goal.title,
        boardId = goal.board.id,
        board = goal.board.name,
        target = goal.target?.name,
        counts = goal.counts.toCounts(),
        agents = data.agents.filter { name -> name.isNotBlank() },
        archivedDone = data.archivedDone.coerceAtLeast(0),
        tasks = data.groups.mapNotNull { group -> group.toColumnTasks() }.toMap()
    )
}

/** A page of goals in the server's order; public for a debug build's stub, as [toGoalDetail] is. */
public fun MeGoalListResponse.toGoalPage(): GoalPage = GoalPage(
    goals = data.goals.map { goal -> goal.toListedGoal() },
    counts = GoalFilterCounts(
        open = data.filters.open.coerceAtLeast(0),
        done = data.filters.done.coerceAtLeast(0),
        noTarget = data.filters.noTarget.coerceAtLeast(0)
    ),
    total = data.total,
    nextPage = data.nextPage
)

/** A count below 0 reads as 0, as the agents' counts do. */
private fun MeGoal.toListedGoal(): ListedGoal = ListedGoal(
    id = id,
    identifier = identifier,
    title = title,
    board = board.name,
    target = target?.name,
    completed = status == MeGoal.Status.completed,
    counts = counts.toCounts(),
    waitingOnYou = waitingOnYou.coerceAtLeast(0),
    hookFailed = hookFailed
)

/** Null for a column this app does not know. */
private fun MeGoalTaskGroup.toColumnTasks(): Pair<BoardColumn, List<GoalTask>>? =
    status.toColumn()?.let { column -> column to tasks.map { task -> task.toTask() } }

/** A review the task does not need is none the person may decide, whatever `reviewable` says. */
private fun MeGoalTask.toTask(): GoalTask = GoalTask(
    id = id,
    identifier = identifier,
    title = title,
    reviewable = needsReview && reviewable,
    agent = agent?.takeIf { name -> name.isNotBlank() },
    inColumnSince = inColumnSince.toInstant()
)

private fun MeGoalTaskGroup.Status.toColumn(): BoardColumn? = when (this) {
    MeGoalTaskGroup.Status.backlog -> BoardColumn.BACKLOG
    MeGoalTaskGroup.Status.ready -> BoardColumn.READY
    MeGoalTaskGroup.Status.doing -> BoardColumn.DOING
    MeGoalTaskGroup.Status.review -> BoardColumn.REVIEW
    MeGoalTaskGroup.Status.done -> BoardColumn.DONE
    MeGoalTaskGroup.Status.unknown_default_open_api -> null
}
