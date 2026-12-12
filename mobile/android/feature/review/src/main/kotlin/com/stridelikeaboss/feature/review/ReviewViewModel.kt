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

/**
 * Holds the review the Review screen shows, from the server, else the copy
 * the cache kept, fetched again when the network comes back. Only the latest
 * request's answer shows, and none from before the screen last closed.
 */
@HiltViewModel
public class ReviewViewModel internal constructor(
    private val source: Lazy<ReviewSource>,
    private val clock: Clock,
    /** False until the decision flow is built, which keeps both buttons disabled. */
    private val actionsBuilt: Boolean
) : ViewModel() {
    @Inject
    internal constructor(source: Lazy<ReviewSource>, clock: Clock) : this(source, clock, actionsBuilt = false)

    private val state = MutableStateFlow(ReviewUiState(actionsBuilt = actionsBuilt))
    internal val uiState: StateFlow<ReviewUiState> = state.asStateFlow()

    private val effects = Channel<ReviewEffect>(Channel.BUFFERED)

    /** The files to open and the decisions to send, once each. */
    internal val requests: Flow<ReviewEffect> = effects.receiveAsFlow()

    /** Bumped by each request, so only the latest one's answer shows. */
    private var request = 0

    /** Bumped by [leave], so an answer that set out for a closed screen is dropped. */
    private var session = 0
    private var following: Job? = null

    /** Shows the review of [taskId]; the one already open keeps what it shows. */
    internal fun open(taskId: Int) {
        if (following != null && state.value.taskId == taskId) return
        forget()
        state.value = ReviewUiState(taskId = taskId, now = clock.instant(), actionsBuilt = actionsBuilt)
        val asked = session
        following = viewModelScope.launch { follow(asked, taskId) }
        viewModelScope.launch { load(asked, taskId) }
    }

    /** The screen went: it forgets the review unless a new configuration brings the screen straight back. */
    internal fun leave(changingConfigurations: Boolean) {
        if (!changingConfigurations) forget()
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

    /** Asks for [decision] on the version shown, by its fingerprint and files version, while its button is enabled. */
    internal fun decide(decision: ReviewDecision) {
        val shown = state.value
        val allowed = if (decision == ReviewDecision.APPROVE) shown.canApprove else shown.canRequestChanges
        val taskId = shown.taskId ?: return
        val fingerprint = shown.reviewFingerprint ?: return
        val filesVersion = shown.filesVersion ?: return
        if (allowed) {
            effects.trySend(
                ReviewEffect.Decide(ReviewDecisionRequest(taskId, decision, fingerprint, filesVersion))
            )
        }
    }

    private fun forget() {
        session += 1
        request += 1
        following?.cancel()
        following = null
        state.value = ReviewUiState(actionsBuilt = actionsBuilt)
    }

    private suspend fun load(asked: Int, taskId: Int) {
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

            ReviewLoad.Gone -> state.update { shown ->
                shown.copy(review = null, fetchedAt = null, notice = null, lastLoadFailed = false, unavailable = true)
            }

            is ReviewLoad.Failed -> fail(asked, started, taskId)
        }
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

    private suspend fun follow(asked: Int, taskId: Int) {
        source.get().online().collect { online ->
            if (asked != session) return@collect
            val cameBack = online && !state.value.online
            state.update { shown -> shown.copy(online = online) }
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

    data class Decide(val request: ReviewDecisionRequest) : ReviewEffect
}

/** A changed file of a review, by its place in the review's stored diffs. */
public data class ReviewFile(val taskId: Int, val index: Int)

/** The two decisions a reviewer makes. */
public enum class ReviewDecision {
    APPROVE,
    REQUEST_CHANGES
}

/** A decision on the version of a review the person saw, which the server refuses with a 409 once it changed. */
public data class ReviewDecisionRequest(
    val taskId: Int,
    val decision: ReviewDecision,
    val reviewFingerprint: String,
    val filesVersion: String
)
