package com.stridelikeaboss.feature.now

import android.os.Bundle
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.DecisionCounts
import com.stridelikeaboss.core.data.DecisionInbox
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.HookAttempt
import com.stridelikeaboss.core.data.TaskActionOutcome
import com.stridelikeaboss.core.data.TaskActions
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
import java.time.Clock
import java.time.Instant
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Holds what the Now screen shows, from the decisions and their live list,
 * and the cards' actions and sheets. An answer that set out before a newer
 * list showed, or before a sign-out, is dropped, so a late answer never
 * replaces a newer one. An open reply comes back after the app's process
 * ended, through the saved state.
 */
@HiltViewModel
public class NowViewModel @Inject internal constructor(
    private val source: Lazy<DecisionSource>,
    private val actions: Lazy<TaskActions>,
    private val clock: Clock,
    saved: SavedStateHandle = SavedStateHandle()
) : ViewModel(),
    NowSession {
    private val state = MutableStateFlow(NowUiState())
    internal val uiState: StateFlow<NowUiState> = state.asStateFlow()

    private val effectChannel = Channel<NowEffect>(Channel.BUFFERED)

    /** What the screen does once, such as opening a review; held while the screen is away, so none is lost. */
    internal val effects: Flow<NowEffect> = effectChannel.receiveAsFlow()

    /** Bumped when a list shows, so an answer that set out before it is dropped. */
    private var version = 0

    /** Bumped by [forget], so an answer that set out before a sign-out is dropped. */
    private var session = 0
    private var following: Job? = null

    /** Cards moved to Backlog here, kept off a pushed list until a load answers or a list without them comes. */
    private var movedAway = emptySet<String>()

    /** The reply open when the app's process ended, until the first list shows its card again. */
    private var kept: KeptReply? = KeptReply.read(saved[KeptReply.KEY])

    init {
        saved.setSavedStateProvider(KeptReply.KEY) {
            (kept ?: KeptReply.of(state.value.sheet))?.bundle() ?: Bundle()
        }
    }

    override fun start() {
        if (following == null) following = viewModelScope.launch { follow(session) }
        viewModelScope.launch { load() }
    }

    override fun forget() {
        session += 1
        version += 1
        following?.cancel()
        following = null
        movedAway = emptySet()
        kept = null
        state.value = NowUiState()
    }

    /** A card the shown list lacks is asked for; before the first list, [start]'s own load brings it. */
    override fun focus(cardId: String?) {
        dismissSheet()
        kept = null
        if (cardId == null) {
            focusShown()
            return
        }
        state.update { now -> now.copy(filter = NowFilter.ALL, focusedCardId = cardId) }
        val shown = state.value
        if (shown.hasAnswer && shown.focusIndex == null) viewModelScope.launch { load() }
    }

    /** The focused card came into view, so a later list does not move the person's scroll. */
    internal fun focusShown() {
        state.update { now -> now.copy(focusedCardId = null) }
    }

    /** A chosen filter drops a focus still waiting for its card. */
    internal fun select(filter: NowFilter) {
        state.update { now -> now.copy(filter = filter, focusedCardId = null) }
    }

    /** Does what [action] does: opens a sheet, moves the task to Backlog, or asks the screen to open where it goes. */
    internal fun act(card: NowCard, action: NowAction) {
        if (!state.value.canTap(card, action)) return
        when (action) {
            NowAction.REPLY -> openReply(card)
            NowAction.MOVE_TO_BACKLOG -> move(card)
            NowAction.VIEW_ATTEMPT -> openAttempt(card)
            NowAction.OPEN_REVIEW, NowAction.OPEN_ON_WEB -> card.destination(action)?.let(::open)
        }
    }

    /** Asks the screen to open [card]'s board, which only the Ready card offers, and only online. */
    internal fun openBoard(card: NowCard) {
        if (card.opensBoard(state.value.isOffline)) open(card.board)
    }

    private fun open(destination: NowDestination) {
        state.update { now -> now.copy(notice = null) }
        viewModelScope.launch { effectChannel.send(NowEffect.Open(destination)) }
    }

    internal fun updateDraft(draft: String) {
        state.update { now ->
            val reply = now.sheet as? NowSheet.Reply
            if (reply == null || reply.sending) now else now.copy(sheet = reply.copy(draft = draft, problem = null))
        }
    }

    /** Sends the open reply once: a second tap while it is on its way does nothing. */
    internal fun sendReply() {
        val shown = state.value
        val reply = shown.sheet as? NowSheet.Reply ?: return
        if (!shown.canSendReply) return
        state.update { now -> now.copy(sheet = reply.copy(sending = true, problem = null)) }
        val asked = session
        viewModelScope.launch {
            val outcome = actions.get().reply(reply.taskId, reply.content)
            if (asked != session) return@launch
            when (outcome) {
                TaskActionOutcome.DONE -> state.update { now -> now.copy(sheet = null, notice = NowNotice.REPLY_SENT) }
                TaskActionOutcome.TASK_MOVED -> taskMoved()
                TaskActionOutcome.NOT_ALLOWED -> keepReply(NowNotice.NOT_ALLOWED)
                TaskActionOutcome.BACKLOG_UNAVAILABLE, TaskActionOutcome.FAILED -> keepReply(NowNotice.FAILED)
            }
        }
    }

    internal fun dismissSheet() {
        state.update { now -> if (now.sheet?.canDismiss == false) now else now.copy(sheet = null) }
    }

    internal fun dismissNotice() {
        state.update { now -> now.copy(notice = null) }
    }

    private fun openReply(card: NowCard) {
        val reply = card.reply() ?: return
        state.update { now -> now.copy(sheet = reply, notice = null) }
    }

    /** Moves [card]'s task to Backlog; its buttons wait until the answer, and a done move takes the card away. */
    private fun move(card: NowCard) {
        val taskId = card.taskId ?: return
        state.update { now -> now.copy(moving = now.moving + card.id, notice = null) }
        val asked = session
        viewModelScope.launch {
            val outcome = actions.get().moveToBacklog(taskId)
            if (asked != session) return@launch
            state.update { now -> now.copy(moving = now.moving - card.id) }
            when (outcome) {
                TaskActionOutcome.DONE -> moved(card)

                TaskActionOutcome.TASK_MOVED -> taskMoved(taskId)

                TaskActionOutcome.NOT_ALLOWED -> state.update { now -> now.copy(notice = NowNotice.NOT_ALLOWED) }

                TaskActionOutcome.BACKLOG_UNAVAILABLE ->
                    state.update { now -> now.copy(notice = NowNotice.BACKLOG_UNAVAILABLE) }

                TaskActionOutcome.FAILED -> state.update { now -> now.copy(notice = NowNotice.FAILED) }
            }
        }
    }

    /** A list built before the move would bring the card back, so a load's is dropped and a push's leaves it out. */
    private suspend fun moved(card: NowCard) {
        version += 1
        movedAway = movedAway + card.id
        state.update { now ->
            val left = now.cards.filterNot { shown -> shown.id == card.id }
            now.copy(
                cards = left,
                counts = now.counts.withoutWaiting(now.cards.size - left.size),
                notice = NowNotice.MOVED_TO_BACKLOG
            )
        }
        load(afterAnswer = true)
    }

    /** A move's answer closes the sheet only when it shows [movedTask] and sends nothing, so another card's draft stays. */
    private suspend fun taskMoved(movedTask: Int? = null) {
        state.update { now ->
            val sheet = now.sheet
            val keep = movedTask != null && sheet != null && (sheet.taskId != movedTask || !sheet.canDismiss)
            now.copy(sheet = if (keep) sheet else null, notice = NowNotice.TASK_MOVED)
        }
        load(afterAnswer = true)
    }

    private fun keepReply(problem: NowNotice) {
        state.update { now ->
            val reply = now.sheet as? NowSheet.Reply
            if (reply == null) now else now.copy(sheet = reply.copy(sending = false, problem = problem))
        }
    }

    /** Opens the goal's last attempt, filling it in when the answer comes, if the sheet still shows that goal. */
    private fun openAttempt(card: NowCard) {
        val goalId = card.taskId ?: return
        state.update { now ->
            now.copy(sheet = NowSheet.Attempt(goalId, card.content.identifier, AttemptState.Loading), notice = null)
        }
        val asked = session
        viewModelScope.launch {
            val attempt = when (val answer = actions.get().lastAttempt(goalId)) {
                is HookAttempt.Reported -> AttemptState.Shown(answer.exitCode, answer.duration)
                HookAttempt.Unavailable -> AttemptState.Unavailable
            }
            if (asked != session) return@launch
            state.update { now ->
                val open = now.sheet as? NowSheet.Attempt
                if (open?.goalId == goalId) now.copy(sheet = open.copy(attempt = attempt)) else now
            }
        }
    }

    /**
     * Shows the server's list, or keeps what shows when it fails, or shows the saved list when nothing does.
     * When [afterAnswer] is true, a failure marks nothing offline, since the action's answer just came from the server.
     */
    private suspend fun load(afterAnswer: Boolean = false) {
        val asked = session
        val started = version
        val result = source.get().load { inbox, fetchedAt ->
            val current = asked == session && started == version
            if (current) {
                movedAway = emptySet()
                show(inbox, fetchedAt)
            }
            current
        }
        if (result is DecisionLoad.Failed && !afterAnswer) fail(asked, started)
    }

    /** A failure after a newer list showed says nothing about the list shown. */
    private suspend fun fail(asked: Int, started: Int) {
        if (asked != session || started != version) return
        state.update { now -> now.copy(lastLoadFailed = true) }
        if (state.value.hasAnswer) return
        val saved = source.get().cached() ?: return
        if (asked != session || started != version) return
        show(saved.inbox, saved.fetchedAt)
        state.update { now -> now.copy(lastLoadFailed = true) }
    }

    private suspend fun follow(asked: Int) = coroutineScope {
        val decisions = source.get()
        launch {
            decisions.live().collect { inbox -> if (asked == session) show(inbox, clock.instant()) }
        }
        launch {
            decisions.reconnects().collect { load() }
        }
        launch {
            decisions.online().collect { online ->
                val cameBack = online && !state.value.online
                state.update { now -> now.copy(online = online) }
                if (cameBack) load()
            }
        }
    }

    private fun show(inbox: DecisionInbox, fetchedAt: Instant) {
        version += 1
        val now = clock.instant()
        val cards = inbox.items.map { decision -> NowCard.of(decision, now) }
        movedAway = movedAway.filterTo(mutableSetOf()) { id -> cards.any { card -> card.id == id } }
        val reopened = kept?.sheet(cards)
        kept = null
        state.update { shown ->
            shown.copy(
                cards = cards.filterNot { card -> card.id in movedAway },
                counts = inbox.counts.withoutWaiting(movedAway.size),
                fetchedAt = fetchedAt,
                lastLoadFailed = false,
                hasAnswer = true,
                sheet = shown.sheet ?: reopened
            )
        }
    }

    /** The server counts one waiting item per card, so a card taken off the screen comes off the count. */
    private fun DecisionCounts.withoutWaiting(hidden: Int): DecisionCounts =
        copy(waiting = (waiting - hidden).coerceAtLeast(0))
}
