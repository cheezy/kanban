package com.stridelikeaboss.feature.now

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.DecisionCounts
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.DecisionKind
import java.time.Instant

/**
 * What the Now screen shows, with the cards in the server's order. The
 * screen is offline while the network is down or the last request failed.
 */
@Immutable
internal data class NowUiState(
    val cards: List<NowCard> = emptyList(),
    val counts: DecisionCounts = DecisionCounts(waiting = 0, heldUp = 0, agentsWorking = 0),
    val filter: NowFilter = NowFilter.ALL,
    val fetchedAt: Instant? = null,
    val online: Boolean = true,
    val lastLoadFailed: Boolean = false,
    val hasAnswer: Boolean = false,
    /** The cards whose move to Backlog is on its way, whose buttons wait for its answer. */
    val moving: Set<String> = emptySet(),
    val notice: NowNotice? = null,
    val sheet: NowSheet? = null,
    /** The card a tap outside the app asked for, until it has come into view. */
    val focusedCardId: String? = null
) {
    /** The rows above the cards, which the screen draws in this order. */
    val leadingRows: List<NowRow>
        get() = NowRow.entries.filter { row ->
            when (row) {
                NowRow.OFFLINE -> offlineSince != null
                NowRow.NOTICE -> notice != null
                NowRow.FILTERS, NowRow.SORTED -> true
            }
        }

    /** The focused card's place in the list, the rows above the cards counted, or null while it does not show. */
    val focusIndex: Int?
        get() = visibleCards.indexOfFirst { card -> card.id == focusedCardId }
            .takeIf { index -> index >= 0 }
            ?.let { index -> leadingRows.size + index }

    fun isMoving(card: NowCard): Boolean = card.id in moving

    /** Whether [card]'s [action] can be tapped: as the card says, and not while its move is on its way. */
    fun canTap(card: NowCard, action: NowAction): Boolean = card.canTap(action, isOffline, isMoving(card))

    /** Whether the open Reply sheet can send its draft now. */
    val canSendReply: Boolean get() = (sheet as? NowSheet.Reply)?.canSend(isOffline) == true

    /** The line under the open Reply sheet's field, or null when it has none. */
    val replyNote: NowText? get() = (sheet as? NowSheet.Reply)?.note(isOffline)

    /** The filter the chips show selected: the chosen one, or All once nothing is left in it. */
    val selectedFilter: NowFilter get() = filter.takeIf { chosen -> count(chosen) > 0 } ?: NowFilter.ALL

    val visibleCards: List<NowCard> get() = cards.filter { card -> selectedFilter.includes(card.kind) }

    fun isSelected(filter: NowFilter): Boolean = filter == selectedFilter

    /** A chip with no card in it cannot be chosen, so a filter never leaves the list blank; All always can. */
    fun canSelect(filter: NowFilter): Boolean = filter == NowFilter.ALL || count(filter) > 0

    /** The summary names what is held up only when something is. */
    val showsHeldUp: Boolean get() = counts.heldUp > 0

    /** The header names the working agents only when one is working. */
    val showsAgentsWorking: Boolean get() = counts.agentsWorking > 0

    val isOffline: Boolean get() = !online || lastLoadFailed

    /** The fetch time the offline banner names, or null when the screen is online or shows nothing fetched. */
    val offlineSince: Instant? get() = fetchedAt.takeIf { isOffline }

    val content: NowContent
        get() = when {
            cards.isNotEmpty() -> NowContent.CARDS
            !hasAnswer -> if (isOffline) NowContent.NOTHING_SAVED else NowContent.LOADING
            else -> NowContent.EMPTY
        }

    fun count(filter: NowFilter): Int = cards.count { card -> filter.includes(card.kind) }
}

/** A row above the cards, in the order the screen draws them. */
internal enum class NowRow { OFFLINE, FILTERS, NOTICE, SORTED }

/** What fills the screen below its filters. */
internal enum class NowContent {
    /** The first answer is on its way. */
    LOADING,

    /** Offline, with nothing saved on the device to show. */
    NOTHING_SAVED,

    /** Nothing waits on the person. */
    EMPTY,
    CARDS
}

/** A filter chip, which keeps the cards of its own kinds. */
internal enum class NowFilter(@param:StringRes val label: Int, private val kinds: Set<DecisionKind>) {
    ALL(DesignR.string.now_filter_all, DecisionKind.entries.toSet()),
    REVIEWS(DesignR.string.now_filter_reviews, setOf(DecisionKind.Review)),
    PROBLEMS(DesignR.string.now_filter_problems, DecisionKind.entries.filter(DecisionKind::isProblem).toSet()),
    READY(DesignR.string.now_filter_ready, setOf(DecisionKind.ReadyEmpty));

    fun includes(kind: DecisionKind): Boolean = kind in kinds
}
