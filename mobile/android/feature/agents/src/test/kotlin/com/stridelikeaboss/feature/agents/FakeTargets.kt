package com.stridelikeaboss.feature.agents

import com.stridelikeaboss.core.data.CachedTargets
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.Target
import com.stridelikeaboss.core.data.TargetSource
import java.time.Instant
import java.time.LocalDate
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/** A [TargetSource] the test answers by hand: each load, the saved list and the network. */
internal class FakeTargets : TargetSource {
    var loads = 0
        private set

    /** What each load answers; a test swaps it to hold an answer back or fail. */
    var answer: suspend () -> Answer = { Answer.List(Targets.all, Targets.fetchedAt) }

    var saved: CachedTargets? = null

    val network = MutableStateFlow(true)

    override suspend fun load(show: (List<Target>, Instant) -> Boolean): DecisionLoad {
        loads += 1
        return when (val next = answer()) {
            is Answer.List -> {
                show(next.targets, next.fetchedAt)
                DecisionLoad.Loaded
            }

            is Answer.Fail -> DecisionLoad.Failed(next.error)
        }
    }

    override suspend fun cached(): CachedTargets? = saved

    override fun online(): Flow<Boolean> = network

    /** Holds the next load's answer until the test sends one through the returned gate. */
    fun holdNext(): CompletableDeferred<Answer> {
        val gate = CompletableDeferred<Answer>()
        answer = { gate.await() }
        return gate
    }

    sealed interface Answer {
        data class List(val targets: kotlin.collections.List<Target>, val fetchedAt: Instant) : Answer

        data class Fail(val error: DecisionError) : Answer
    }
}

/** The Targets board's list, as the contract can carry it, at a fixed minute. */
internal object Targets {
    val fetchedAt: Instant = Instant.parse("2026-12-17T14:00:00Z")

    val launch = Target(
        id = 31,
        name = "Q1 launch",
        status = "at_risk",
        due = LocalDate.of(2026, 12, 15),
        estimate = LocalDate.of(2026, 12, 19),
        goalCount = 5,
        completed = 6,
        total = 20,
        owner = true,
        canOpen = true,
        archived = false
    )

    val billing = launch.copy(
        id = 32,
        name = "Billing migration",
        status = "on_track",
        due = LocalDate.of(2027, 1, 9),
        estimate = LocalDate.of(2027, 1, 4),
        goalCount = 1,
        completed = 1,
        total = 1,
        owner = false,
        canOpen = false
    )

    val audit = launch.copy(
        id = 33,
        name = "Security audit",
        status = "missed",
        due = LocalDate.of(2026, 11, 30),
        estimate = null,
        goalCount = 2,
        completed = 3,
        total = 8,
        owner = false,
        canOpen = null
    )

    val docs = launch.copy(
        id = 34,
        name = "Docs refresh",
        status = "complete",
        due = LocalDate.of(2026, 10, 1),
        estimate = LocalDate.of(2026, 9, 28),
        goalCount = 1,
        completed = 4,
        total = 4,
        owner = true,
        canOpen = null,
        archived = true
    )

    val leaderboard = launch.copy(id = 35, name = "Leaderboard", status = "paused", owner = false, canOpen = false)

    val all = listOf(launch, billing, audit, docs, leaderboard)
}
