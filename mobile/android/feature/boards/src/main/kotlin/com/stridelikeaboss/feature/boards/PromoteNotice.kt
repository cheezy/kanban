package com.stridelikeaboss.feature.boards

import androidx.annotation.DrawableRes
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.PromoteResult
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.StatusTone

/** What the last promote did, worded, with the notice's tone and icon, until it is closed or the column changes. */
@Immutable
internal data class PromoteNotice(val text: BoardsText, val tone: StatusTone, @param:DrawableRes val icon: Int) {
    companion object {
        /** A move says how many moved and how many were already in Ready; a refusal says why nothing moved. */
        fun of(result: PromoteResult): PromoteNotice = when (result) {
            is PromoteResult.Moved -> moved(result.count, result.alreadyReady)

            is PromoteResult.NotPromotable ->
                problem(BoardsText.plural(DesignR.plurals.boards_promote_not_promotable, result.count))

            PromoteResult.Conflict -> problem(BoardsText(DesignR.string.boards_promote_conflict))

            PromoteResult.Forbidden -> problem(BoardsText(DesignR.string.boards_promote_forbidden))

            PromoteResult.Full -> problem(BoardsText(DesignR.string.boards_promote_full))

            PromoteResult.NoReadyColumn -> problem(BoardsText(DesignR.string.boards_promote_no_ready))

            PromoteResult.Gone -> problem(BoardsText(DesignR.string.boards_promote_gone))

            PromoteResult.GoalTooLarge -> problem(BoardsText(DesignR.string.boards_promote_goal_too_large))

            PromoteResult.Failed -> problem(BoardsText(DesignR.string.boards_promote_failed))
        }

        private fun moved(count: Int, already: Int): PromoteNotice {
            val moved = BoardsText.plural(DesignR.plurals.boards_promote_moved, count)
            val ready = BoardsText.plural(DesignR.plurals.boards_promote_already, already)
            val text = when {
                already == 0 -> moved
                count == 0 -> ready
                else -> BoardsText(DesignR.string.boards_promote_moved_and_already, listOf(moved, ready))
            }
            return PromoteNotice(text, StatusTone.Done, R.drawable.ic_boards_moved)
        }

        private fun problem(text: BoardsText): PromoteNotice =
            PromoteNotice(text, StatusTone.Blocked, DesignR.drawable.ic_warning)
    }
}
