package com.stridelikeaboss.feature.agents

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.GoalDetail
import com.stridelikeaboss.core.data.GoalDetailSource
import com.stridelikeaboss.core.data.GoalLoad
import dagger.Lazy
import dagger.hilt.android.lifecycle.HiltViewModel
import java.time.Clock
import java.time.Instant
import javax.inject.Inject
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Holds the goal the Goal screen shows, from the server, else the copy the
 * cache kept. An answer that set out before a newer one showed, or for
 * another goal or person, is dropped. After a 404 no copy shows, saved or
 * not, until the server answers with the goal again.
 */
@HiltViewModel
public class GoalViewModel @Inject internal constructor(
    private val source: Lazy<GoalDetailSource>,
    private val clock: Clock
) : ViewModel(),
    AgentsSession {
    private val state = MutableStateFlow(GoalUiState())
    internal val uiState: StateFlow<GoalUiState> = state.asStateFlow()

    /** The shown goal's identifier, for the shell's top bar. */
    public val title: StateFlow<GoalTitle?> =
        state.map { shown -> shown.title }.stateIn(viewModelScope, SharingStarted.Eagerly, null)

    private val effectChannel = Channel<GoalEffect>(Channel.BUFFERED)

    /** What the screen does once, such as opening a task; held while the screen is away, so none is lost. */
    internal val effects: Flow<GoalEffect> = effectChannel.receiveAsFlow()

    /** Bumped by each request, so an older answer that lands after a newer one never replaces it. */
    private var requests = 0

    /** The request whose answer, the goal or a 404, shows; a saved copy is no answer. */
    private var shownRequest = 0

    /** Bumped when another goal opens and by [forget], so an answer that set out before is dropped. */
    private var session = 0

    /** Follows the connection while the screen shows. */
    private var following: Job? = null

    /** The goal the rows show, whose times [countMinutes] counts again. */
    private var shown: GoalDetail? = null

    /** The shell came back to the front: the goal on screen loads again. */
    override fun start() {
        val goalId = state.value.goalId ?: return
        if (following != null) reload(goalId)
    }

    override fun forget() {
        following?.cancel()
        following = null
        session += 1
        shown = null
        state.value = GoalUiState()
    }

    /** The screen of [goalId] shows. A goal it showed before, as behind a task, stays while it loads again. */
    internal fun open(goalId: Int) {
        val same = state.value.goalId == goalId
        if (same && following != null) return
        if (!same) {
            forget()
            state.value = GoalUiState(goalId = goalId)
        }
        val asked = session
        following = viewModelScope.launch { follow(asked, goalId) }
        reload(goalId)
    }

    /**
     * The screen of [goalId] went, unless a new configuration brings it
     * straight back. A goal opened in its place, whose screen comes before
     * the old one goes, stays followed.
     */
    internal fun leave(goalId: Int, changingConfigurations: Boolean) {
        if (changingConfigurations || state.value.goalId != goalId) return
        following?.cancel()
        following = null
    }

    /** A pull to refresh: asks again and replaces what shows, the saved copy too. */
    internal fun refresh() {
        val goalId = state.value.goalId ?: return
        if (state.value.refreshing) return
        val asked = session
        state.update { now -> now.copy(refreshing = true) }
        viewModelScope.launch {
            load(asked, goalId)
            if (asked == session) state.update { now -> now.copy(refreshing = false) }
        }
    }

    /** Counts each row's time in its column again on each minute while the screen collects it. */
    internal suspend fun countMinutes(): Unit = eachMinute(clock) {
        shown?.let { detail ->
            val content = GoalDetailContent.of(detail, clock.instant())
            state.update { now -> now.copy(goal = content) }
        }
    }

    /** Opens the review the person may decide, else the read-only task, as the row's content chose. */
    internal fun openRow(row: GoalRowContent): Unit = ask(row.opens)

    internal fun showGoals(): Unit = ask(GoalEffect.ShowGoals)

    private fun ask(effect: GoalEffect) {
        viewModelScope.launch { effectChannel.send(effect) }
    }

    private fun reload(goalId: Int) {
        val asked = session
        viewModelScope.launch { load(asked, goalId) }
    }

    /** Shows the server's goal, or that it is gone, or keeps what shows when neither came. */
    private suspend fun load(asked: Int, goalId: Int) {
        requests += 1
        val request = requests
        val result = source.get().load(goalId) { detail, fetchedAt ->
            val current = isNewest(asked, request)
            if (current) {
                shownRequest = request
                show(detail, fetchedAt)
            }
            current
        }
        if (!isNewest(asked, request)) return
        when (result) {
            GoalLoad.LOADED -> Unit
            GoalLoad.GONE -> showGone(request)
            GoalLoad.FAILED -> fail(asked, request, goalId)
        }
    }

    private fun isNewest(asked: Int, request: Int): Boolean = asked == session && request > shownRequest

    /** What shows stays; with nothing shown the saved copy does, unless an answer landed while the cache was read. */
    private suspend fun fail(asked: Int, request: Int, goalId: Int) {
        if (state.value.awaitsAnswer) {
            val kept = source.get().cached(goalId)
            if (!isNewest(asked, request)) return
            if (kept != null && state.value.awaitsAnswer) show(kept.detail, kept.fetchedAt)
        }
        state.update { now -> now.copy(lastLoadFailed = true) }
    }

    /** Follows the connection, asking again when it comes back, until [leave] ends it. */
    private suspend fun follow(asked: Int, goalId: Int) {
        source.get().online().collect { online ->
            val cameBack = online && !state.value.online
            state.update { now -> now.copy(online = online) }
            if (cameBack) load(asked, goalId)
        }
    }

    private fun show(detail: GoalDetail, fetchedAt: Instant) {
        shown = detail
        val content = GoalDetailContent.of(detail, clock.instant())
        state.update { now ->
            now.copy(goal = content, fetchedAt = fetchedAt, lastLoadFailed = false, gone = false)
        }
    }

    /** The source forgot the saved copy before it said the goal is gone. */
    private fun showGone(request: Int) {
        shownRequest = request
        shown = null
        state.update { now -> now.copy(goal = null, fetchedAt = null, lastLoadFailed = false, gone = true) }
    }
}
