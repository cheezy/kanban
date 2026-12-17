package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.MeBoard
import com.stridelikeaboss.core.network.generated.models.MeBoardCounts
import com.stridelikeaboss.core.network.generated.models.MeBoardListResponse
import com.stridelikeaboss.core.network.generated.models.MeCardLabel
import com.stridelikeaboss.core.network.generated.models.MeColumnPageResponse
import com.stridelikeaboss.core.network.generated.models.MeTaskCard

/** The person's boards as the app shows them; public for a debug build's stub, which reads the fixtures. */
public fun MeBoardListResponse.toBoards(): List<Board> = `data`.map { board -> board.toBoard() }

/** An access the app does not know reads as read-only, so the phone never offers a change it may not make. */
private fun MeBoard.toBoard(): Board = Board(
    id = id,
    name = name,
    readOnly = access != MeBoard.Access.owner && access != MeBoard.Access.modify,
    group = group(),
    counts = counts.toMap(),
    idleAgents = idleAgents
)

/** A workspace board with no workspace, or a group the app does not know, files under shared. */
private fun MeBoard.group(): BoardGroup {
    val space = workspace
    return when {
        group == MeBoard.Group.workspace && space != null -> BoardGroup.Workspace(space.id, space.name)
        group == MeBoard.Group.personal -> BoardGroup.Personal
        else -> BoardGroup.Shared
    }
}

private fun MeBoardCounts.toMap(): Map<BoardColumn, Int> = mapOf(
    BoardColumn.BACKLOG to backlog,
    BoardColumn.READY to ready,
    BoardColumn.DOING to doing,
    BoardColumn.REVIEW to review,
    BoardColumn.DONE to done
)

/** One page of [column] as the app shows it; public for the same debug stub. */
public fun MeColumnPageResponse.toColumnPage(column: BoardColumn): ColumnPage = `data`.let { page ->
    ColumnPage(
        boardId = page.boardId,
        column = column,
        cards = page.tasks.map { card -> card.toBoardCard() },
        goals = page.goals.map { goal -> BoardGoal(goal.id, goal.identifier, goal.title, goal.done, goal.total) },
        page = page.page,
        total = page.total,
        nextPage = page.nextPage
    )
}

private fun MeTaskCard.toBoardCard(): BoardCard = BoardCard(
    id = id,
    identifier = identifier,
    title = title,
    priority = priority.value,
    parentId = parentId,
    label = label?.let { BoardLabel(it.name, it.color.toLabelColor()) },
    criteriaCount = criteriaCount,
    keyFilesCount = keyFilesCount,
    securityCount = securityConsiderationsCount
)

private fun MeCardLabel.Color.toLabelColor(): LabelColor = when (this) {
    MeCardLabel.Color.red -> LabelColor.RED
    MeCardLabel.Color.orange -> LabelColor.ORANGE
    MeCardLabel.Color.yellow -> LabelColor.YELLOW
    MeCardLabel.Color.green -> LabelColor.GREEN
    MeCardLabel.Color.teal -> LabelColor.TEAL
    MeCardLabel.Color.blue -> LabelColor.BLUE
    MeCardLabel.Color.purple -> LabelColor.PURPLE
    MeCardLabel.Color.pink -> LabelColor.PINK
    MeCardLabel.Color.gray, MeCardLabel.Color.unknown_default_open_api -> LabelColor.GRAY
}
