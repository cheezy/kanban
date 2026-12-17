package com.stridelikeaboss.feature.boards

import com.stridelikeaboss.core.data.ColumnPage

/** No picked task or goal; the switch and the rest stay as they are. */
internal fun BoardsUiState.unpicked(): BoardsUiState =
    copy(picked = emptySet(), pickedGoals = emptySet(), pickedGoalOf = emptyMap())

/** Only the picks [page] still holds, for a page that is the whole column. */
internal fun BoardsUiState.keepingOnly(page: ColumnPage): BoardsUiState {
    val cardIds = page.cards.mapTo(mutableSetOf()) { card -> card.id }
    val goalIds = page.goals.mapTo(mutableSetOf()) { goal -> goal.id }
    return copy(
        picked = picked.filterTo(mutableSetOf()) { id -> id in cardIds },
        pickedGoals = pickedGoals.filterTo(mutableSetOf()) { id -> id in goalIds },
        pickedGoalOf = pickedGoalOf.filterKeys { id -> id in cardIds }
    )
}

/**
 * Notes the goal of each picked task the page shows, then lets a picked goal
 * take in its picked tasks, so a task a later page brings is never sent twice.
 */
internal fun BoardsUiState.absorbed(): BoardsUiState {
    val shownGoalOf = page?.cards.orEmpty()
        .filter { card -> card.id in picked }
        .mapNotNull { card -> card.parentId?.let { goalId -> card.id to goalId } }
    val goalOf = pickedGoalOf + shownGoalOf
    val held = picked.filterTo(mutableSetOf()) { id -> goalOf[id]?.let { goalId -> goalId in pickedGoals } == true }
    return copy(picked = picked - held, pickedGoalOf = goalOf - held)
}

/** [picks] in the order [shownIds] shows them, then those no longer shown in id order. */
internal fun inOrder(shownIds: List<Int>, picks: Set<Int>): List<Int> =
    shownIds.filter { id -> id in picks } + (picks - shownIds.toSet()).sorted()
