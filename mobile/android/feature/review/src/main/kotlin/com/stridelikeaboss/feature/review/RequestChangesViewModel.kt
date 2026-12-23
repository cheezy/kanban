package com.stridelikeaboss.feature.review

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.ReviewSource
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
import java.time.OffsetDateTime
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.yield

/**
 * The Request changes sheet over the review shown: the notes, kept through a
 * rotation and while the sheet is dismissed, sent once, and the sheet closed
 * when they went through or the review left the person's hands. A close asked
 * for while the notes are on their way waits for the answer.
 */
@HiltViewModel
public class RequestChangesViewModel @Inject internal constructor(
    private val flow: RequestChangesFlow,
    private val reviews: Lazy<ReviewSource>,
    private val saved: SavedStateHandle
) : ViewModel() {
    private val state = MutableStateFlow(RequestChangesUiState(text = saved[TEXT] ?: ""))
    internal val uiState: StateFlow<RequestChangesUiState> = state.asStateFlow()

    private val outcomes = Channel<ChangesOutcome>(Channel.BUFFERED)

    /** What a send meant for the review behind the sheet, once each. */
    internal val settled: Flow<ChangesOutcome> = outcomes.receiveAsFlow()

    private var following: Job? = null
    private var closeAfterSend = false
    private val holds = TaskHolds()

    /** A screen of [taskId]'s review came, over which the sheet may open. */
    internal fun enter(taskId: Int) {
        holds.enter(taskId)
    }

    /** Opens the sheet on [target], with the notes kept for that task. */
    internal fun open(target: ChangesTarget) {
        val shown = state.value
        if (shown.sending) return
        val kept = if (saved.get<Int>(TASK) == target.taskId) shown.text else ""
        saved[TASK] = target.taskId
        saved[TEXT] = kept
        saved[OPEN] = true
        saved[REQUESTED_AT] = target.reviewRequestedAt
        state.value = RequestChangesUiState(target = target, text = kept, online = shown.online)
        if (following == null) following = viewModelScope.launch { follow() }
    }

    /**
     * The review of [target] shows: its sheet opens again where the app's
     * process ended with it open, on the version the notes were written about,
     * so the server refuses them once the agent has sent another.
     */
    internal fun resume(target: ChangesTarget) {
        val wasOpen = saved.get<Boolean>(OPEN) == true && saved.get<Int>(TASK) == target.taskId
        if (wasOpen && !state.value.open) open(target.copy(reviewRequestedAt = saved[REQUESTED_AT]))
    }

    /** The saved state keeps no more than [KEPT] characters: a pasted log would be too large for Android to save. */
    internal fun type(text: String) {
        if (state.value.sending) return
        saved[TEXT] = text.take(KEPT)
        state.update { shown -> shown.copy(text = text) }
    }

    /** Adds [finding]'s note at the end, after a blank line, while its chip is enabled. */
    internal fun add(finding: ChangesFinding) {
        val shown = state.value
        if (shown.chips.none { chip -> chip.finding == finding && chip.enabled }) return
        val written = shown.text.trimEnd()
        type(if (written.isEmpty()) finding.note else "$written\n\n${finding.note}")
    }

    /** Cancel, or a swipe down: the sheet goes and the notes stay for the next open, unless sending. */
    internal fun dismiss() {
        if (state.value.sending) return
        stopFollowing()
        saved.remove<Boolean>(OPEN)
        state.update { shown -> shown.copy(target = null, problem = null, planRequired = false) }
    }

    internal fun dismissProblem() {
        state.update { shown -> shown.copy(problem = null) }
    }

    internal fun dismissPlan() {
        state.update { shown -> shown.copy(planRequired = false) }
    }

    internal fun send() {
        val shown = state.value
        val target = shown.target ?: return
        if (!shown.canSend) return
        val notes = shown.sentNotes
        state.update { sending -> sending.copy(sending = true, problem = null, planRequired = false) }
        viewModelScope.launch { settle(target, flow.send(target, notes)) }
    }

    /** The review went away (a reload's 404, a sign-out, a route): the sheet and its notes go. */
    internal fun close() {
        if (state.value.sending) {
            closeAfterSend = true
            return
        }
        closeAfterSend = false
        stopFollowing()
        saved.remove<Int>(TASK)
        saved.remove<String>(TEXT)
        saved.remove<Boolean>(OPEN)
        saved.remove<OffsetDateTime>(REQUESTED_AT)
        state.value = RequestChangesUiState(online = state.value.online)
    }

    /**
     * A screen of [taskId]'s review went: its sheet and notes go once the
     * frame that took it is over, unless a new configuration brings the
     * screen back or another screen of that review came.
     */
    internal fun leave(taskId: Int, changingConfigurations: Boolean) {
        holds.leave(taskId)
        if (changingConfigurations) return
        viewModelScope.launch {
            yield()
            if (taskId !in holds && saved.get<Int>(TASK) == taskId) close()
        }
    }

    private fun settle(target: ChangesTarget, result: ChangesResult) {
        state.update { shown -> shown.copy(sending = false) }
        when (result) {
            ChangesResult.Sent -> finish(
                ChangesOutcome.Sent(target.taskId, ChangesRequestedNotice(target.identifier, target.agent))
            )

            is ChangesResult.Conflict -> finish(ChangesOutcome.Conflict(target.taskId, result.conflict))

            ChangesResult.Gone -> finish(ChangesOutcome.Gone(target.taskId))

            ChangesResult.PlanRequired -> state.update { shown -> shown.copy(planRequired = true) }

            is ChangesResult.Problem -> state.update { shown -> shown.copy(problem = result.problem) }
        }
        if (closeAfterSend) close()
    }

    private fun finish(outcome: ChangesOutcome) {
        close()
        outcomes.trySend(outcome)
    }

    private suspend fun follow() {
        reviews.get().online().collect { online -> state.update { shown -> shown.copy(online = online) } }
    }

    private fun stopFollowing() {
        following?.cancel()
        following = null
    }

    private companion object {
        const val TASK = "request_changes_task"
        const val TEXT = "request_changes_text"
        const val OPEN = "request_changes_open"
        const val REQUESTED_AT = "request_changes_requested_at"

        /** Past any notes the server takes, whose longest are [ChangesNotes.MAX_CODEPOINTS] pairs of characters. */
        const val KEPT = 2 * ChangesNotes.MAX_CODEPOINTS + 1
    }
}
