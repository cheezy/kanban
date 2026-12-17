package com.stridelikeaboss.feature.boards

import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
import com.stridelikeaboss.core.data.BoardCard
import com.stridelikeaboss.core.data.LabelColor
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideColors
import com.stridelikeaboss.core.designsystem.component.Priority

/** A task card as the board draws it, with its counts line already worded and whether its check shows and is on. */
@Immutable
internal data class BoardCardContent(
    val id: Int,
    val identifier: String,
    val title: String,
    val priority: Priority?,
    val labelName: String?,
    val labelColor: LabelColor,
    val counts: List<BoardsText>,
    val checkable: Boolean,
    val picked: Boolean,
    /** The task's goal, which [BoardColumnSections] sets it under when the page names that goal. */
    val parentId: Int? = null,
    /** Picked because its goal is (W3040): the check shows on and cannot change. */
    val pickedWithGoal: Boolean = false,
    /** Whether a tap may change the check now. */
    val canToggle: Boolean = true
) {
    /** What TalkBack reads for the card's check: Select and its identifier. */
    val checkLabel: BoardsText get() = BoardsText(DesignR.string.boards_promote_select, listOf(identifier))

    /** What TalkBack says of a check its goal holds on, or null for a check of the task's own. */
    val checkState: BoardsText? get() = BoardsText(DesignR.string.boards_promote_with_goal).takeIf { pickedWithGoal }

    companion object {
        fun of(
            card: BoardCard,
            checkable: Boolean,
            picked: Boolean,
            withGoal: Boolean = false,
            canToggle: Boolean = true
        ): BoardCardContent = BoardCardContent(
            id = card.id,
            identifier = card.identifier,
            title = card.title,
            priority = Priority.fromApi(card.priority),
            labelName = card.label?.name,
            labelColor = card.label?.color ?: LabelColor.GRAY,
            counts = listOf(
                BoardsText.plural(DesignR.plurals.boards_card_criteria, card.criteriaCount),
                BoardsText.plural(DesignR.plurals.boards_card_files, card.keyFilesCount),
                security(card.securityCount)
            ),
            checkable = checkable,
            picked = checkable && (picked || withGoal),
            parentId = card.parentId,
            pickedWithGoal = checkable && withGoal,
            canToggle = checkable && canToggle && !withGoal
        )

        private fun security(count: Int): BoardsText = if (count == 0) {
            BoardsText(DesignR.string.boards_no_security)
        } else {
            BoardsText.plural(DesignR.plurals.boards_card_security, count)
        }
    }
}

/** The label chip's text colour, the design's `label-*` token. */
internal fun LabelColor.ink(colors: StrideColors): Color = when (this) {
    LabelColor.GRAY -> colors.labelGray
    LabelColor.RED -> colors.labelRed
    LabelColor.ORANGE -> colors.labelOrange
    LabelColor.YELLOW -> colors.labelYellow
    LabelColor.GREEN -> colors.labelGreen
    LabelColor.TEAL -> colors.labelTeal
    LabelColor.BLUE -> colors.labelBlue
    LabelColor.PURPLE -> colors.labelPurple
    LabelColor.PINK -> colors.labelPink
}

/** The label chip's fill, the design's `label-*-soft` token. */
internal fun LabelColor.fill(colors: StrideColors): Color = when (this) {
    LabelColor.GRAY -> colors.labelGraySoft
    LabelColor.RED -> colors.labelRedSoft
    LabelColor.ORANGE -> colors.labelOrangeSoft
    LabelColor.YELLOW -> colors.labelYellowSoft
    LabelColor.GREEN -> colors.labelGreenSoft
    LabelColor.TEAL -> colors.labelTealSoft
    LabelColor.BLUE -> colors.labelBlueSoft
    LabelColor.PURPLE -> colors.labelPurpleSoft
    LabelColor.PINK -> colors.labelPinkSoft
}
