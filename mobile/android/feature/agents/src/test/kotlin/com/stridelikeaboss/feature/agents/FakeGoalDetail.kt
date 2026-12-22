package com.stridelikeaboss.feature.agents

import com.stridelikeaboss.core.data.AgentGoalCounts
import com.stridelikeaboss.core.data.BoardColumn
import com.stridelikeaboss.core.data.CachedGoal
import com.stridelikeaboss.core.data.GoalDetail
import com.stridelikeaboss.core.data.GoalDetailSource
import com.stridelikeaboss.core.data.GoalLoad
import com.stridelikeaboss.core.data.GoalTask
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * A [GoalDetailSource] the test answers by hand. It keeps what the screen
 * showed and forgets it before it says the goal is gone, as the repository does.
 */
internal class FakeGoalDetail : GoalDetailSource {
    /** The goal ids asked for, in order. */
    val asked = mutableListOf<Int>()

    /** What each load answers; a test swaps it to hold an answer back or fail. */
    var answer: suspend () -> Answer = { Answer.Shown(GoalDetails.seats) }

    val saved = mutableMapOf<Int, CachedGoal>()

    /** How often the saved copy was read. */
    var reads = 0
        private set

    /** What a read of the saved copy waits for, when a test holds it back. */
    var savedGate: CompletableDeferred<Unit>? = null

    val network = MutableStateFlow(true)

    override suspend fun load(goalId: Int, show: (GoalDetail, Instant) -> Boolean): GoalLoad {
        asked += goalId
        return when (val next = answer()) {
            is Answer.Shown -> {
                if (show(next.detail, next.at)) saved[goalId] = CachedGoal(next.detail, next.at)
                GoalLoad.LOADED
            }

            Answer.Gone -> {
                saved -= goalId
                GoalLoad.GONE
            }

            Answer.Failed -> GoalLoad.FAILED
        }
    }

    override suspend fun cached(goalId: Int): CachedGoal? {
        reads += 1
        val kept = saved[goalId]
        savedGate?.await()
        return kept
    }

    override fun online(): Flow<Boolean> = network

    /** Holds the next load's answer until the test sends one through the returned gate. */
    fun holdNext(): CompletableDeferred<Answer> {
        val gate = CompletableDeferred<Answer>()
        answer = { gate.await() }
        return gate
    }

    sealed interface Answer {
        data class Shown(val detail: GoalDetail, val at: Instant = GoalDetails.fetchedAt) : Answer

        data object Gone : Answer

        data object Failed : Answer
    }
}

/** The Goal board's goal, as the contract can carry it, at a fixed minute. */
internal object GoalDetails {
    val fetchedAt: Instant = Instant.parse("2026-12-17T14:00:00Z")

    val review = task(2608, "Show the seat count on the invoice", agent = "Codex", waited = Duration.ofMinutes(41))
        .copy(reviewable = true)

    val doing = task(2611, "Charge for a seat added mid-cycle", agent = "Claude", waited = Duration.ofMinutes(9))

    /** 9 tasks, 2 of its 4 done ones archived. */
    val seats = GoalDetail(
        id = 512,
        identifier = "G512",
        title = "Organization seats",
        boardId = 7,
        board = "Sales",
        target = "Q4 Organizations launch",
        counts = AgentGoalCounts(total = 9, completed = 4, doing = 2, review = 1, blocked = 0),
        agents = listOf("Claude", "Codex", "Cursor"),
        archivedDone = 2,
        tasks = mapOf(
            BoardColumn.BACKLOG to listOf(
                task(2615, "Refund a seat removed mid-cycle", agent = null, waited = Duration.ofDays(3))
            ),
            BoardColumn.READY to listOf(
                task(2613, "Warn the owner before the last seat", agent = null, waited = Duration.ofHours(5))
            ),
            BoardColumn.DOING to listOf(
                doing,
                task(2610, "List members by seat", agent = "Cursor", waited = Duration.ofHours(2))
            ),
            BoardColumn.REVIEW to listOf(review),
            BoardColumn.DONE to listOf(
                task(2605, "Count seats per organization", agent = "Claude", waited = Duration.ofDays(1)),
                task(2604, "Add the seats table", agent = "Claude", waited = Duration.ofDays(2))
            )
        )
    )

    /** A goal nobody started, in no target. */
    val empty = seats.copy(
        target = null,
        counts = AgentGoalCounts(total = 0, completed = 0, doing = 0, review = 0, blocked = 0),
        agents = emptyList(),
        archivedDone = 0,
        tasks = emptyMap()
    )

    /** A goal whose tasks are all done and archived. */
    val archivedTasks = empty.copy(
        counts = AgentGoalCounts(total = 2, completed = 2, doing = 0, review = 0, blocked = 0),
        archivedDone = 2
    )

    /** A task that has been in its column for [waited] at [fetchedAt]. */
    fun task(id: Int, title: String, agent: String?, waited: Duration): GoalTask = GoalTask(
        id = id,
        identifier = "W$id",
        title = title,
        reviewable = false,
        agent = agent,
        inColumnSince = fetchedAt.minus(waited)
    )

    /** The state the screen shows of [detail], fetched at [fetchedAt] and seen at [now]. */
    fun state(detail: GoalDetail, now: Instant = fetchedAt): GoalUiState = GoalUiState(
        goalId = detail.id,
        goal = GoalDetailContent.of(detail, now),
        fetchedAt = fetchedAt
    )
}
