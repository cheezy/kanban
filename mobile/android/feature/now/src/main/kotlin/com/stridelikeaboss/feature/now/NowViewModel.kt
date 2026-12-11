package com.stridelikeaboss.feature.now

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.DecisionInbox
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSource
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
 * Holds what the Now screen shows, from the decisions and their live list.
 * An answer that set out before a newer list showed, or before a sign-out,
 * is dropped, so a late answer never replaces a newer one.
 */
@HiltViewModel
public class NowViewModel @Inject internal constructor(
    private val source: Lazy<DecisionSource>,
    private val clock: Clock
) : ViewModel(),
    NowSession {
    private val state = MutableStateFlow(NowUiState())
    internal val uiState: StateFlow<NowUiState> = state.asStateFlow()

    /** Bumped when a list shows, so an answer that set out before it is dropped. */
    private var version = 0

    /** Bumped by [forget], so an answer that set out before a sign-out is dropped. */
    private var session = 0
    private var following: Job? = null

    override fun start() {
        if (following == null) following = viewModelScope.launch { follow(session) }
        viewModelScope.launch { load() }
    }

    override fun forget() {
        session += 1
        version += 1
        following?.cancel()
        following = null
        state.value = NowUiState()
    }

    internal fun select(filter: NowFilter) {
        state.update { now -> now.copy(filter = filter) }
    }

    /** Shows the server's list, or keeps what shows when it fails, or shows the saved list when nothing does. */
    private suspend fun load() {
        val asked = session
        val started = version
        val result = source.get().load { inbox, fetchedAt ->
            val current = asked == session && started == version
            if (current) show(inbox, fetchedAt)
            current
        }
        if (result is DecisionLoad.Failed) fail(asked, started)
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
        state.update { shown ->
            shown.copy(
                cards = inbox.items.map { decision -> NowCard.of(decision, now) },
                counts = inbox.counts,
                fetchedAt = fetchedAt,
                lastLoadFailed = false,
                hasAnswer = true
            )
        }
    }
}
