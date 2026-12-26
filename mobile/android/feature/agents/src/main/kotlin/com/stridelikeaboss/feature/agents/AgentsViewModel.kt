package com.stridelikeaboss.feature.agents

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.stridelikeaboss.core.data.AgentRoster
import com.stridelikeaboss.core.data.AgentSource
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.designsystem.component.GoalContent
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
 * Holds what the Agents tab shows, from the roster and its live states. An
 * answer that set out before a newer roster showed, or before a sign-out, is
 * dropped, so a late answer never replaces a newer one.
 */
@HiltViewModel
public class AgentsViewModel @Inject internal constructor(
    private val source: Lazy<AgentSource>,
    private val clock: Clock,
    private val saved: SavedStateHandle
) : ViewModel(),
    AgentsSession {
    private val state = MutableStateFlow(AgentsUiState(side = savedSide()))
    internal val uiState: StateFlow<AgentsUiState> = state.asStateFlow()

    private val effectChannel = Channel<AgentsEffect>(Channel.BUFFERED)

    /** What the screen does once, such as opening a goal; held while the screen is away, so none is lost. */
    internal val effects: Flow<AgentsEffect> = effectChannel.receiveAsFlow()

    /** Bumped when a roster shows, so an answer that set out before it is dropped. */
    private var version = 0

    /** Bumped by [forget], so an answer that set out before a sign-out is dropped. */
    private var session = 0
    private var following: Job? = null

    /** The roster the rows show, counted again by [countMinutes]. */
    private var shown: AgentRoster? = null

    override fun start() {
        if (following == null) following = viewModelScope.launch { follow(session) }
        viewModelScope.launch { load() }
    }

    override fun forget() {
        session += 1
        version += 1
        following?.cancel()
        following = null
        saved[SIDE_KEY] = AgentsSide.AGENTS.name
        shown = null
        state.value = AgentsUiState()
    }

    /** Counts each row's Last active again on each minute while the screen collects it. */
    internal suspend fun countMinutes(): Unit = eachMinute(clock) { recount() }

    private fun recount() {
        val roster = shown ?: return
        val now = clock.instant()
        state.update { current ->
            current.copy(rows = roster.agents.map { agent -> AgentRowContent.of(agent, now) })
        }
    }

    /** The Agents side, which a waiting agent's push and a link to the agents lead to. */
    override fun selectAgents(): Unit = select(AgentsSide.AGENTS)

    /** The Goals side, which a target that can't be opened leads to. */
    override fun selectGoals(): Unit = select(AgentsSide.GOALS)

    /** The Targets side, which a link to a target that can't be opened leads to. */
    override fun selectTargets(): Unit = select(AgentsSide.TARGETS)

    internal fun select(side: AgentsSide) {
        saved[SIDE_KEY] = side.name
        state.update { now -> now.copy(side = side) }
    }

    /** Asks the shell to open the shown card [goal] by its id, found by instance: identifiers repeat across boards. */
    internal fun openGoal(goal: GoalContent) {
        val card = state.value.goals.firstOrNull { shown -> shown.content === goal } ?: return
        viewModelScope.launch { effectChannel.send(AgentsEffect.OpenGoal(card.id)) }
    }

    private fun savedSide(): AgentsSide =
        saved.get<String>(SIDE_KEY)?.let { name -> AgentsSide.entries.firstOrNull { side -> side.name == name } }
            ?: AgentsSide.AGENTS

    /** Shows the server's roster, or keeps what shows when it fails, or shows the saved roster when nothing does. */
    private suspend fun load() {
        val asked = session
        val started = version
        val result = source.get().load { roster, fetchedAt ->
            val current = asked == session && started == version
            if (current) show(roster, fetchedAt)
            current
        }
        if (result is DecisionLoad.Failed) fail(asked, started)
    }

    /** A failure after a newer roster showed says nothing about the roster shown. */
    private suspend fun fail(asked: Int, started: Int) {
        if (asked != session || started != version) return
        state.update { now -> now.copy(lastLoadFailed = true) }
        if (state.value.hasAnswer) return
        val kept = source.get().cached() ?: return
        if (asked != session || started != version) return
        show(kept.roster, kept.fetchedAt)
        state.update { now -> now.copy(lastLoadFailed = true) }
    }

    private suspend fun follow(asked: Int) = coroutineScope {
        val agents = source.get()
        launch {
            agents.live().collect { roster -> if (asked == session) show(roster, clock.instant()) }
        }
        launch {
            agents.reconnects().collect { load() }
        }
        launch {
            agents.online().collect { online ->
                val cameBack = online && !state.value.online
                state.update { now -> now.copy(online = online) }
                if (cameBack) load()
            }
        }
    }

    /** Replaces what shows with [roster], each agent's last activity counted back from this minute. */
    private fun show(roster: AgentRoster, fetchedAt: Instant) {
        version += 1
        this.shown = roster
        val now = clock.instant()
        state.update { shown ->
            shown.copy(
                rows = roster.agents.map { agent -> AgentRowContent.of(agent, now) },
                goals = roster.goals.map(AgentGoalCard::of),
                fetchedAt = fetchedAt,
                lastLoadFailed = false,
                hasAnswer = true
            )
        }
    }

    private companion object {
        const val SIDE_KEY = "agents.side"
    }
}
