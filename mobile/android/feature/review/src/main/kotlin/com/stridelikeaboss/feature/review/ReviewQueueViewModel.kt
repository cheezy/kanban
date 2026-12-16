package com.stridelikeaboss.feature.review

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.ReviewQueue
import com.stridelikeaboss.core.data.ReviewQueueSource
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
import java.time.Clock
import java.time.Instant
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Holds what the Review queue shows, fetched again on each inbox change. Only
 * the latest request's answer shows, and none from before a sign-out, so a
 * late answer never replaces a newer one or reaches the cache.
 */
@HiltViewModel
public class ReviewQueueViewModel @Inject internal constructor(
    private val source: Lazy<ReviewQueueSource>,
    private val clock: Clock
) : ViewModel(),
    ReviewSession {
    private val state = MutableStateFlow(ReviewQueueUiState())
    internal val uiState: StateFlow<ReviewQueueUiState> = state.asStateFlow()

    /** Bumped by each request, so only the latest one's answer shows. */
    private var request = 0

    /** Bumped by [forget], so an answer that set out before a sign-out is dropped. */
    private var session = 0
    private var following: Job? = null

    override fun start() {
        if (following == null) following = viewModelScope.launch { follow(session) }
        viewModelScope.launch { load() }
    }

    override fun forget() {
        session += 1
        request += 1
        following?.cancel()
        following = null
        state.value = ReviewQueueUiState()
    }

    override fun nextAfter(taskId: Int): Int? = state.value.nextAfter(taskId)

    /** Pull to refresh: fetches the queue again, with the indicator showing until the answer. */
    internal fun refresh() {
        if (state.value.refreshing) return
        state.update { now -> now.copy(refreshing = true) }
        val asked = session
        viewModelScope.launch {
            load()
            if (asked == session) state.update { now -> now.copy(refreshing = false) }
        }
    }

    /** Shows the server's queue, or keeps what shows when it fails, or shows the saved queue when nothing does. */
    private suspend fun load() {
        val asked = session
        request += 1
        val started = request
        val result = source.get().load { queue, fetchedAt ->
            val current = asked == session && started == request
            if (current) show(queue, fetchedAt)
            current
        }
        if (result is DecisionLoad.Failed) fail(asked, started)
    }

    /** A failure after a newer request set out says nothing about the queue shown. */
    private suspend fun fail(asked: Int, started: Int) {
        if (asked != session || started != request) return
        state.update { now -> now.copy(lastLoadFailed = true) }
        if (state.value.hasAnswer) return
        val saved = source.get().cached() ?: return
        if (asked != session || started != request) return
        show(saved.queue, saved.fetchedAt)
        state.update { now -> now.copy(lastLoadFailed = true) }
    }

    private suspend fun follow(asked: Int) = coroutineScope {
        val queue = source.get()
        launch {
            queue.inboxChanges().collect { if (asked == session) launch { load() } }
        }
        launch {
            queue.reconnects().collect { if (asked == session) launch { load() } }
        }
        launch {
            queue.online().collect { online ->
                val cameBack = online && !state.value.online
                state.update { now -> now.copy(online = online) }
                if (cameBack) load()
            }
        }
    }

    private fun show(queue: ReviewQueue, fetchedAt: Instant) {
        val now = clock.instant()
        val rows = queue.reviews.map { review -> ReviewQueueRow.of(review, now) }
        state.update { shown ->
            shown.copy(rows = rows, fetchedAt = fetchedAt, lastLoadFailed = false, hasAnswer = true)
        }
    }
}

/** What the app's shell calls as the person signs in, comes back to the front and signs out. */
public interface ReviewSession {
    /** Loads the queue and follows its changes, once signed in. */
    public fun start()

    /** Forgets the queue at Sign in, dropping any answer still on its way. */
    public fun forget()

    /** The review the Approved toast's Next opens after [taskId], or null when the queue holds no other. */
    public fun nextAfter(taskId: Int): Int?
}
