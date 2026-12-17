package com.stridelikeaboss.feature.agents

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.Target
import com.stridelikeaboss.core.data.TargetSource
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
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
 * Holds what the Targets side shows, from `GET /api/me/targets`, the saved
 * list while offline and a pull to refresh. An answer that set out before a
 * newer one showed, or before a sign-out, is dropped, so a late answer never
 * replaces a newer one.
 */
@HiltViewModel
public class TargetsViewModel @Inject internal constructor(private val source: Lazy<TargetSource>) :
    ViewModel(),
    AgentsSession {
    private val state = MutableStateFlow(TargetsUiState())
    internal val uiState: StateFlow<TargetsUiState> = state.asStateFlow()

    private val effectChannel = Channel<TargetsEffect>(Channel.BUFFERED)

    /** What the side does once, such as opening a target; held while the screen is away, so none is lost. */
    internal val effects: Flow<TargetsEffect> = effectChannel.receiveAsFlow()

    /** Bumped by each request, so an older answer that lands after a newer one never replaces it. */
    private var requests = 0

    /** The request whose answer shows. */
    private var shownRequest = 0

    /** Bumped by [forget], so an answer that set out before a sign-out is dropped. */
    private var session = 0
    private var following: Job? = null

    override fun start() {
        if (following == null) following = viewModelScope.launch { follow(session) }
        viewModelScope.launch { load() }
    }

    override fun forget() {
        session += 1
        following?.cancel()
        following = null
        state.value = TargetsUiState()
    }

    /** A pull to refresh: asks again and replaces what shows, the saved copy too. */
    internal fun refresh() {
        if (state.value.refreshing) return
        state.update { now -> now.copy(refreshing = true) }
        viewModelScope.launch {
            load()
            state.update { now -> now.copy(refreshing = false) }
        }
    }

    /** Asks the shell to open [row]'s Target screen, which only a row that opens does. */
    internal fun openTarget(row: TargetRowContent) {
        if (!row.opens) return
        viewModelScope.launch { effectChannel.send(TargetsEffect.OpenTarget(row.id)) }
    }

    /** Shows the server's list, or keeps what shows when it fails, or shows the saved list when nothing does. */
    private suspend fun load() {
        val asked = session
        requests += 1
        val request = requests
        val result = source.get().load { targets, fetchedAt ->
            val current = asked == session && request > shownRequest
            if (current) show(targets, fetchedAt, request)
            current
        }
        if (result is DecisionLoad.Failed) fail(asked, request)
    }

    /** A failure after a newer answer showed says nothing about the list shown. */
    private suspend fun fail(asked: Int, request: Int) {
        if (asked != session || request <= shownRequest) return
        state.update { now -> now.copy(lastLoadFailed = true) }
        if (state.value.hasAnswer) return
        val kept = source.get().cached() ?: return
        if (asked != session || request <= shownRequest) return
        show(kept.targets, kept.fetchedAt, request)
        state.update { now -> now.copy(lastLoadFailed = true) }
    }

    /** Follows the connection, asking again when it comes back. */
    private suspend fun follow(asked: Int) {
        source.get().online().collect { online ->
            val cameBack = online && !state.value.online
            state.update { now -> now.copy(online = online) }
            if (cameBack && asked == session) load()
        }
    }

    private fun show(targets: List<Target>, fetchedAt: Instant, request: Int) {
        shownRequest = request
        state.update { shown ->
            shown.copy(
                rows = targets.map(TargetRowContent::of),
                fetchedAt = fetchedAt,
                lastLoadFailed = false,
                hasAnswer = true
            )
        }
    }
}

/** What the Targets side asks the shell to do once. */
internal sealed interface TargetsEffect {
    /** Open the Target screen of [targetId]. */
    data class OpenTarget(val targetId: Int) : TargetsEffect
}
