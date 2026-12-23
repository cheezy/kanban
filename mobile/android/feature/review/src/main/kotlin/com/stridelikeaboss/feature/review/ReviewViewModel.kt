package com.stridelikeaboss.feature.review

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewConflict
import com.stridelikeaboss.core.data.ReviewLoad
import com.stridelikeaboss.core.data.ReviewSource
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
import java.time.Clock
import java.time.Instant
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
 * Holds the review the Review screen shows, from the server, else the copy
 * the cache kept, fetched again when the network comes back. Only the latest
 * request's answer shows, and none from before the screen last closed or
 * after the review was approved, or changes were requested, here.
 */
@HiltViewModel
public class ReviewViewModel @Inject internal constructor(
    private val source: Lazy<ReviewSource>,
    private val clock: Clock,
    private val approver: ApproveFlow,
    private val prompts: ApprovalPrompts
) : ViewModel() {
    private val state = MutableStateFlow(ReviewUiState())
    internal val uiState: StateFlow<ReviewUiState> = state.asStateFlow()

    private val effects = Channel<ReviewEffect>(Channel.BUFFERED)

    /** The files to open, the sheet to open or close and the places to go, once each. */
    internal val requests: Flow<ReviewEffect> = effects.receiveAsFlow()

    /** Bumped by each request, so only the latest one's answer shows. */
    private var request = 0

    /** Bumped by [leave], so an answer that set out for a closed screen is dropped. */
    private var session = 0
    private var following: Job? = null
    private val holds = TaskHolds()

    /** A screen of [taskId]'s review came. */
    internal fun enter(taskId: Int) {
        holds.enter(taskId)
    }

    /** Shows the review of [taskId]; the one already open keeps what it shows. */
    internal fun open(taskId: Int) {
        if (following != null && state.value.taskId == taskId) return
        forget()
        state.value = ReviewUiState(taskId = taskId, now = clock.instant())
        val asked = session
        following = viewModelScope.launch { follow(asked, taskId) }
        viewModelScope.launch { load(asked, taskId) }
    }

    /**
     * A screen of [taskId] went: once the frame that took it is over, the
     * review is forgotten, unless a new configuration brings the screen
     * back, another screen holds the task or another review shows.
     * [onDecidedLeft] hears of a decided review that went that way.
     */
    internal fun leave(taskId: Int, changingConfigurations: Boolean, onDecidedLeft: () -> Unit = {}) {
        holds.leave(taskId)
        if (changingConfigurations) return
        viewModelScope.launch {
            yield()
            if (taskId in holds || state.value.taskId != taskId) return@launch
            val decided = state.value.decided
            forget()
            if (decided) onDecidedLeft()
        }
    }

    /** Shows what a decision's 409 said, which disables both buttons until a reload. */
    internal fun showConflict(conflict: ReviewConflict) {
        val now = clock.instant()
        state.update { shown -> shown.copy(notice = ReviewNotice(conflict), now = now) }
    }

    /** Fetches the review again, as the Resubmitted notice's Reload asks. */
    internal fun reload() {
        val taskId = state.value.taskId ?: return
        state.update { shown -> shown.copy(notice = null) }
        val asked = session
        viewModelScope.launch { load(asked, taskId) }
    }

    /** Opens [row] when the server stored its diff; any other row stays where it is. */
    internal fun openFile(row: ReviewFileRow) {
        val taskId = state.value.taskId ?: return
        val index = row.file.index ?: return
        effects.trySend(ReviewEffect.OpenFile(ReviewFile(taskId, index)))
    }

    /** Approves the version shown here, or opens the Request changes sheet on it, while that button is enabled. */
    internal fun decide(decision: ReviewDecision) {
        val shown = state.value
        val allowed = if (decision == ReviewDecision.APPROVE) shown.canApprove else shown.canRequestChanges
        val taskId = shown.taskId ?: return
        val fingerprint = shown.reviewFingerprint ?: return
        val content = shown.review ?: return
        when {
            !allowed -> Unit

            decision == ReviewDecision.APPROVE -> approve(
                ApproveRequest(taskId, fingerprint, content.review.reviewRequestedAt),
                content.review
            )

            else -> effects.trySend(ReviewEffect.RequestChanges(content.changesTarget()))
        }
    }

    /** Shows what a request for changes on the review shown came to; one for another review is dropped. */
    internal fun settleChanges(outcome: ChangesOutcome) {
        val shown = state.value
        if (outcome.taskId != shown.taskId) return
        when (outcome) {
            is ChangesOutcome.Sent -> {
                // Drops a load already on its way, whose answer would show the review again.
                request += 1
                state.update { current -> current.copy(changesRequested = outcome.notice, reloading = false) }
            }

            is ChangesOutcome.Conflict -> showConflict(outcome.conflict)

            is ChangesOutcome.Gone -> state.update { current ->
                current.copy(review = null, fetchedAt = null, notice = null, unavailable = true)
            }
        }
    }

    /** Closes the notice that said why the last approval did not go through. */
    internal fun dismissProblem() {
        state.update { shown -> shown.copy(problem = null) }
    }

    /** Closes the Organization plan notice. */
    internal fun dismissPlan() {
        state.update { shown -> shown.copy(planRequired = false) }
    }

    /** The Approved toast's Next: the host opens the next review waiting. */
    internal fun next() {
        effects.trySend(ReviewEffect.Next)
    }

    /** The plan notice's See the plans: the host opens the plans page. */
    internal fun seePlans() {
        effects.trySend(ReviewEffect.SeePlans)
    }

    /** Approve on tablet or web: the host opens this review on the web, while that button is enabled. */
    internal fun openOnWeb() {
        val shown = state.value
        val taskId = shown.taskId ?: return
        if (shown.canOpenOnWeb) effects.trySend(ReviewEffect.OpenOnWeb(taskId))
    }

    private fun approve(request: ApproveRequest, review: Review) {
        val asked = session
        state.update { shown -> shown.copy(approving = true, problem = null, planRequired = false) }
        viewModelScope.launch {
            val result = approver.approve(request, prompts.prompt(review))
            if (asked == session) settle(asked, request.taskId, result, review)
        }
    }

    private suspend fun settle(asked: Int, taskId: Int, result: ApproveResult, review: Review) {
        state.update { shown -> shown.copy(approving = false) }
        when (result) {
            ApproveResult.Approved -> {
                // Drops a load already on its way, whose answer would show the review again.
                request += 1
                state.update { shown -> shown.copy(approved = ApprovedNotice(review.holdsUp), reloading = false) }
            }

            ApproveResult.Cancelled -> Unit

            is ApproveResult.Conflict -> showConflict(result.conflict)

            ApproveResult.Gone -> state.update { shown ->
                shown.copy(review = null, fetchedAt = null, notice = null, unavailable = true)
            }

            ApproveResult.TooLarge -> {
                state.update { shown -> shown.copy(refused = RefusedReview(review.reviewRequestedAt)) }
                load(asked, taskId)
            }

            ApproveResult.PlanRequired -> state.update { shown -> shown.copy(planRequired = true) }

            is ApproveResult.Problem -> state.update { shown -> shown.copy(problem = result.problem) }
        }
    }

    private fun forget() {
        session += 1
        request += 1
        following?.cancel()
        following = null
        state.value = ReviewUiState()
    }

    private suspend fun load(asked: Int, taskId: Int) {
        if (state.value.decided) return
        request += 1
        val started = request
        val result = source.get().load(taskId) { review, fetchedAt ->
            val current = asked == session && started == request
            if (current) show(review, fetchedAt)
            current
        }
        if (asked != session || started != request) return
        when (result) {
            ReviewLoad.Loaded -> Unit

            ReviewLoad.Gone -> {
                state.update { shown ->
                    shown.copy(
                        review = null,
                        fetchedAt = null,
                        notice = null,
                        lastLoadFailed = false,
                        unavailable = true
                    )
                }
                // A sheet open on the review has nothing left to ask for changes on.
                effects.trySend(ReviewEffect.CloseChanges)
            }

            is ReviewLoad.Failed -> fail(asked, started, taskId)
        }
        if (asked == session && started == request) state.update { shown -> shown.copy(reloading = false) }
    }

    /** A failure keeps what shows; with nothing shown, the cache's copy shows, marked offline. */
    private suspend fun fail(asked: Int, started: Int, taskId: Int) {
        state.update { shown -> shown.copy(lastLoadFailed = true) }
        if (state.value.review != null) return
        val saved = source.get().cached(taskId) ?: return
        if (asked != session || started != request) return
        show(saved.review, saved.fetchedAt)
        state.update { shown -> shown.copy(lastLoadFailed = true) }
    }

    /**
     * Loads the review again when the connection comes back. Until the latest
     * load answers, the copy shown stays marked offline and undecidable: the
     * agent may have sent another version meanwhile.
     */
    private suspend fun follow(asked: Int, taskId: Int) {
        source.get().online().collect { online ->
            if (asked != session) return@collect
            val cameBack = online && !state.value.online
            state.update { shown -> shown.copy(online = online, reloading = cameBack && !shown.decided) }
            if (cameBack) load(asked, taskId)
        }
    }

    private fun show(review: Review, fetchedAt: Instant) {
        val now = clock.instant()
        val content = ReviewContent(review)
        state.update { shown ->
            shown.copy(review = content, fetchedAt = fetchedAt, lastLoadFailed = false, unavailable = false, now = now)
        }
    }
}

/** What the Review screen asks of its host, once each. */
internal sealed interface ReviewEffect {
    data class OpenFile(val file: ReviewFile) : ReviewEffect

    /** Request changes: the host opens its sheet on the review shown. */
    data class RequestChanges(val target: ChangesTarget) : ReviewEffect

    /** The review left the person's hands while shown: the host closes the sheet on it. */
    data object CloseChanges : ReviewEffect

    /** The Approved toast's Next. */
    data object Next : ReviewEffect

    /** The Organization plan notice's See the plans. */
    data object SeePlans : ReviewEffect

    /** Approve on tablet or web: the host opens the review of [taskId] on the web. */
    data class OpenOnWeb(val taskId: Int) : ReviewEffect
}

/** A changed file of a review, by its place in the review's stored diffs. */
public data class ReviewFile(val taskId: Int, val index: Int)

/** The two decisions a reviewer makes. */
public enum class ReviewDecision {
    APPROVE,
    REQUEST_CHANGES
}
