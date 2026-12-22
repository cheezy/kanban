package com.stridelikeaboss.feature.agents

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.GoalListSource
import com.stridelikeaboss.core.data.GoalPage
import com.stridelikeaboss.core.data.GoalsFilter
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
 * Holds what the Goals side shows, from `GET /api/me/goals`, which filters
 * and pages the goals. Each filter keeps its own rows. An answer that set out
 * before a newer first page showed, or before a sign-out, is dropped, so a
 * late answer never replaces a newer one.
 */
@HiltViewModel
public class GoalsViewModel @Inject internal constructor(private val source: Lazy<GoalListSource>) :
    ViewModel(),
    AgentsSession {
    private val state = MutableStateFlow(GoalsUiState())
    internal val uiState: StateFlow<GoalsUiState> = state.asStateFlow()

    private val effectChannel = Channel<GoalsEffect>(Channel.BUFFERED)

    /** What the side does once, such as opening a goal; held while the screen is away, so none is lost. */
    internal val effects: Flow<GoalsEffect> = effectChannel.receiveAsFlow()

    /** Bumped by each request of any filter, so an older answer never replaces a newer one. */
    private var requests = 0

    /** The request whose first page each filter shows. */
    private val shownRequests = mutableMapOf<GoalsFilter, Int>()

    /** The request whose answer the counts come from. */
    private var countsRequest = 0

    /** Bumped by [forget], so an answer that set out before a sign-out is dropped. */
    private var session = 0
    private var following: Job? = null

    override fun start() {
        if (following == null) following = viewModelScope.launch { follow() }
        viewModelScope.launch { load(state.value.filter) }
    }

    /** Clears the side, so the next person starts on Open with none of these goals. */
    override fun forget() {
        session += 1
        following?.cancel()
        following = null
        state.value = GoalsUiState()
    }

    /** Shows [filter]'s own rows at once and asks for its first page again. */
    internal fun select(filter: GoalsFilter) {
        if (filter == state.value.filter) return
        state.update { now -> now.copy(filter = filter) }
        viewModelScope.launch { load(filter) }
    }

    /** A pull to refresh: asks for the chosen filter's first page again. */
    internal fun refresh() {
        if (state.value.refreshing) return
        val asked = session
        state.update { now -> now.copy(refreshing = true) }
        viewModelScope.launch {
            load(state.value.filter)
            if (asked == session) state.update { now -> now.copy(refreshing = false) }
        }
    }

    /** Asks for the chosen filter's next page, one at a time. */
    internal fun showMore() {
        val shown = state.value
        val next = shown.list.nextPage
        if (next == null || !shown.canShowMore) return
        change(shown.filter) { list -> list.copy(loadingMore = true) }
        viewModelScope.launch { more(shown.filter, next) }
    }

    /** Asks the shell to open [row]'s Goal screen. */
    internal fun openGoal(row: ListedGoalContent) {
        viewModelScope.launch { effectChannel.send(GoalsEffect.OpenGoal(row.id)) }
    }

    /** Shows the server's first page, or keeps what shows when it fails, or shows the saved page when nothing does. */
    private suspend fun load(filter: GoalsFilter) {
        val asked = session
        val request = nextRequest()
        val result = source.get().load(filter, FIRST_PAGE) { page, fetchedAt ->
            val current = asked == session && request > shownRequest(filter)
            if (current) {
                shownRequests[filter] = request
                count(page, request)
                show(filter, page, fetchedAt)
            }
            current
        }
        if (result is DecisionLoad.Failed) fail(filter, asked, request)
    }

    /** A failure after a newer answer showed says nothing about the list shown. */
    private suspend fun fail(filter: GoalsFilter, asked: Int, request: Int) {
        if (asked != session || request <= shownRequest(filter)) return
        change(filter) { list -> list.copy(lastLoadFailed = true) }
        if (state.value.list(filter).hasAnswer) return
        val kept = source.get().cached(filter) ?: return
        if (asked != session || request <= shownRequest(filter)) return
        state.update { now -> now.copy(counts = now.counts ?: kept.page.counts) }
        show(filter, kept.page, kept.fetchedAt)
        change(filter) { list -> list.copy(lastLoadFailed = true) }
    }

    /** Adds page [next] under [filter]'s rows, or reads them again from page 1 when the filter's total changed. */
    private suspend fun more(filter: GoalsFilter, next: Int) {
        val asked = session
        val base = shownRequest(filter)
        val request = nextRequest()
        var changed = false
        source.get().load(filter, next) { page, _ ->
            val current = asked == session && base == shownRequest(filter)
            if (current) {
                count(page, request)
                changed = page.total != state.value.list(filter).total
                if (!changed) append(filter, page)
            }
            current
        }
        if (changed) load(filter)
        // A first page shown since then ended this ask itself.
        if (asked == session && base == shownRequest(filter)) {
            change(filter) { list -> list.copy(loadingMore = false) }
        }
    }

    /** Follows the connection until [forget] stops it, asking again when it comes back. */
    private suspend fun follow() {
        source.get().online().collect { online ->
            val cameBack = online && !state.value.online
            state.update { now -> now.copy(online = online) }
            if (cameBack) load(state.value.filter)
        }
    }

    private fun show(filter: GoalsFilter, page: GoalPage, fetchedAt: Instant) = change(filter) {
        GoalsFilterList(
            rows = page.goals.map(ListedGoalContent::of),
            total = page.total,
            nextPage = page.nextPage,
            fetchedAt = fetchedAt,
            hasAnswer = true
        )
    }

    /** A goal that moved onto this page while it was read shows once, where it already stands. */
    private fun append(filter: GoalsFilter, page: GoalPage) = change(filter) { list ->
        list.copy(
            rows = (list.rows + page.goals.map(ListedGoalContent::of)).distinctBy { row -> row.id },
            nextPage = page.nextPage
        )
    }

    /** Takes the counts [page] carries, unless a newer answer gave them. */
    private fun count(page: GoalPage, request: Int) {
        if (request <= countsRequest) return
        countsRequest = request
        state.update { now -> now.copy(counts = page.counts) }
    }

    private fun change(filter: GoalsFilter, by: (GoalsFilterList) -> GoalsFilterList) =
        state.update { now -> now.changing(filter, by) }

    private fun shownRequest(filter: GoalsFilter): Int = shownRequests[filter] ?: 0

    private fun nextRequest(): Int {
        requests += 1
        return requests
    }

    private companion object {
        const val FIRST_PAGE = 1
    }
}

/** What the Goals side asks the shell to do once. */
internal sealed interface GoalsEffect {
    /** Open the Goal screen of [goalId]. */
    data class OpenGoal(val goalId: Int) : GoalsEffect
}
