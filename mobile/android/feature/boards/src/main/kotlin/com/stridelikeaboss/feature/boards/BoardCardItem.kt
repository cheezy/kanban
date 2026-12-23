package com.stridelikeaboss.feature.boards

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.stridelikeaboss.core.designsystem.StrideTextStyles
import com.stridelikeaboss.core.designsystem.StrideTheme
import com.stridelikeaboss.core.designsystem.component.PriorityDot
import com.stridelikeaboss.core.designsystem.component.textScaled
import com.stridelikeaboss.core.designsystem.component.wrapping

/**
 * The board's `.tcard`: the identifier and priority dot with the first label
 * at the end, the title and the counts line; on a Backlog the person may
 * change, the `.check` before it, and a ring while the check is on.
 */
@Composable
internal fun BoardCardItem(
    card: BoardCardContent,
    onOpen: () -> Unit,
    onToggle: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = StrideTheme.colors
    Surface(
        onClick = onOpen,
        modifier = modifier.fillMaxWidth().testTag(BoardsTags.CARD),
        shape = RoundedCornerShape(CARD_RADIUS),
        color = colors.surface,
        border = BorderStroke(card.ringWidth, card.ringColor(colors.line, colors.strideOrangeInk))
    ) {
        Row(Modifier.padding(start = card.startInset, top = 12.dp, end = 12.dp, bottom = 12.dp)) {
            if (card.checkable) CardCheck(card, onToggle)
            CardBody(card, Modifier.weight(1f))
        }
    }
}

@Composable
private fun CardBody(card: BoardCardContent, modifier: Modifier) {
    val colors = StrideTheme.colors
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(card.identifier, color = colors.ink3, style = StrideTextStyles.code)
            card.priority?.let { priority -> PriorityDot(priority) }
            Spacer(Modifier.weight(1f))
            card.labelName?.let { name -> LabelChip(name, card) }
        }
        Text(card.title, color = colors.ink, style = StrideTextStyles.cardTitle.wrapping())
        FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for (count in card.counts) {
                Text(boardsString(count), color = colors.ink3, style = StrideTextStyles.footnote.wrapping())
            }
        }
    }
}

/** The design's `.chip` in the label's own colours. */
@Composable
private fun LabelChip(name: String, card: BoardCardContent) {
    val colors = StrideTheme.colors
    Box(
        Modifier
            .heightIn(min = textScaled(CHIP_HEIGHT))
            .background(card.labelColor.fill(colors), CircleShape)
            .padding(horizontal = 7.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(name, color = card.labelColor.ink(colors), style = StrideTextStyles.chip.wrapping())
    }
}

/** The card's check, its 48 dp target starting at the card's edge, where the board's 12 dp padding puts the box. */
@Composable
private fun CardCheck(card: BoardCardContent, onToggle: () -> Unit) {
    val spec = BoardCheckSpec(
        picked = card.picked,
        enabled = card.canToggle,
        label = boardsString(card.checkLabel),
        state = card.checkState?.let { state -> boardsString(state) },
        hint = null,
        onToggle = onToggle
    )
    BoardCheck(spec, BoardsTags.CHECK, Modifier.size(CHECK_TARGET), Alignment.TopCenter, squareInset = 4.dp)
}

/** A checkable card's check target reaches its edge; the others keep the board's 12 dp padding. */
private val BoardCardContent.startInset get() = if (checkable) 0.dp else 12.dp

private val BoardCardContent.ringWidth get() = if (picked) 2.dp else 1.dp

private fun BoardCardContent.ringColor(line: Color, picked: Color): Color = if (this.picked) picked else line

private val CARD_RADIUS = 12.dp
private val CHECK_TARGET = 48.dp
private const val CHIP_HEIGHT = 20f
