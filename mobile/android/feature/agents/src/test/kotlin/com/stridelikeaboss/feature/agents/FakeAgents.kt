package com.stridelikeaboss.feature.agents

import com.stridelikeaboss.core.data.AgentRoster
import com.stridelikeaboss.core.data.AgentSource
import com.stridelikeaboss.core.data.CachedRoster
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.DecisionLoad
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow

/** An [AgentSource] the test answers by hand: each load, the saved roster, the pushes and the network. */
internal class FakeAgents : AgentSource {
    var loads = 0
        private set

    /** What each load answers; a test swaps it to hold an answer back or fail. */
    var answer: suspend () -> Answer = { Answer.Roster(Agents.roster, Agents.now) }

    /** Whether each answer handed to the screen was shown. */
    val shown = mutableListOf<Boolean>()
    var saved: CachedRoster? = null
    val pushes = MutableSharedFlow<AgentRoster>()
    val reconnected = MutableSharedFlow<Unit>()
    val network = MutableStateFlow(true)

    override suspend fun load(show: (AgentRoster, Instant) -> Boolean): DecisionLoad {
        loads += 1
        return when (val next = answer()) {
            is Answer.Roster -> {
                shown += show(next.roster, next.fetchedAt)
                DecisionLoad.Loaded
            }

            is Answer.Fail -> DecisionLoad.Failed(next.error)
        }
    }

    override suspend fun cached(): CachedRoster? = saved

    override fun live(): Flow<AgentRoster> = pushes

    override fun reconnects(): Flow<Unit> = reconnected

    override fun online(): Flow<Boolean> = network

    /** Holds the next load's answer until the test sends one through the returned gate. */
    fun holdNext(): CompletableDeferred<Answer> {
        val gate = CompletableDeferred<Answer>()
        answer = { gate.await() }
        return gate
    }

    sealed interface Answer {
        data class Roster(val roster: AgentRoster, val fetchedAt: Instant) : Answer

        data class Fail(val error: DecisionError) : Answer
    }
}
