package com.stridelikeaboss.feature.agents

import com.stridelikeaboss.core.data.AgentGoalCounts
import com.stridelikeaboss.core.data.CachedTarget
import com.stridelikeaboss.core.data.StallReason
import com.stridelikeaboss.core.data.StalledAgent
import com.stridelikeaboss.core.data.StalledGoal
import com.stridelikeaboss.core.data.Target
import com.stridelikeaboss.core.data.TargetDetail
import com.stridelikeaboss.core.data.TargetDetailSource
import com.stridelikeaboss.core.data.TargetGoal
import com.stridelikeaboss.core.data.TargetLoad
import com.stridelikeaboss.core.data.TargetRisk
import com.stridelikeaboss.core.data.TargetSlip
import java.time.Instant
import java.time.LocalDate
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * A [TargetDetailSource] the test answers by hand. It keeps what the screen
 * showed and forgets it before it says the target is gone, as the repository does.
 */
internal class FakeTargetDetail : TargetDetailSource {
    /** The target ids asked for, in order. */
    val asked = mutableListOf<Int>()

    /** What each load answers; a test swaps it to hold an answer back or fail. */
    var answer: suspend () -> Answer = { Answer.Shown(TargetDetails.atRisk) }

    val saved = mutableMapOf<Int, CachedTarget>()

    /** How often the saved copy was read. */
    var reads = 0
        private set

    /** What a read of the saved copy waits for, when a test holds it back. */
    var savedGate: CompletableDeferred<Unit>? = null

    val network = MutableStateFlow(true)

    override suspend fun load(targetId: Int, show: (TargetDetail, Instant) -> Boolean): TargetLoad {
        asked += targetId
        return when (val next = answer()) {
            is Answer.Shown -> {
                if (show(next.detail, next.at)) saved[targetId] = CachedTarget(next.detail, next.at)
                TargetLoad.LOADED
            }

            Answer.Gone -> {
                saved -= targetId
                TargetLoad.GONE
            }

            Answer.Failed -> TargetLoad.FAILED
        }
    }

    override suspend fun cached(targetId: Int): CachedTarget? {
        reads += 1
        val kept = saved[targetId]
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
        data class Shown(val detail: TargetDetail, val at: Instant = TargetDetails.fetchedAt) : Answer

        data object Gone : Answer

        data object Failed : Answer
    }
}

/** The Target board's target, as the contract can carry it, at a fixed minute. */
internal object TargetDetails {
    val fetchedAt: Instant = Instant.parse("2026-12-17T14:00:00Z")

    val header = Target(
        id = 31,
        name = "Q4 Organizations launch",
        status = "at_risk",
        due = LocalDate.of(2026, 12, 15),
        estimate = LocalDate.of(2026, 12, 22),
        goalCount = 4,
        completed = 15,
        total = 24,
        owner = true,
        canOpen = true,
        archived = false
    )

    val seats = TargetGoal(
        id = 512,
        identifier = "G512",
        title = "Organization seats",
        board = "Sales",
        completed = false,
        counts = AgentGoalCounts(total = 9, completed = 4, doing = 2, review = 1, blocked = 0),
        waitingOnYou = 1,
        hookFailed = false
    )

    val billing = seats.copy(
        id = 514,
        identifier = "G514",
        title = "Billing currency",
        counts = AgentGoalCounts(total = 5, completed = 1, doing = 0, review = 0, blocked = 0)
    )

    val audit = seats.copy(
        id = 509,
        identifier = "G509",
        title = "Audit log signing",
        board = "Platform",
        completed = true,
        counts = AgentGoalCounts(total = 6, completed = 6, doing = 0, review = 0, blocked = 0),
        waitingOnYou = 0,
        hookFailed = true
    )

    val invites = audit.copy(
        id = 507,
        identifier = "G507",
        title = "Seat invites",
        board = "Sales",
        counts = AgentGoalCounts(total = 4, completed = 4, doing = 0, review = 0, blocked = 0),
        hookFailed = false
    )

    val slip = TargetSlip(estimate = LocalDate.of(2026, 12, 22), targetDate = LocalDate.of(2026, 12, 15))

    val stalledSeats = StalledGoal(
        id = 512,
        identifier = "G512",
        title = "Organization seats",
        agents = listOf(StalledAgent("Claude", listOf(StallReason.STUCK)))
    )

    val atRisk = TargetDetail(
        target = header,
        goals = listOf(seats, billing, audit, invites),
        risk = TargetRisk(slip, listOf(stalledSeats))
    )

    val archived = TargetDetail(
        target = header.copy(status = "complete", estimate = null, completed = 24, archived = true),
        goals = listOf(audit, invites),
        risk = null
    )

    val empty = TargetDetail(
        target = header.copy(status = "on_track", estimate = null, goalCount = 0, completed = 0, total = 0),
        goals = emptyList(),
        risk = null
    )

    /** The state the screen shows of [detail], fetched at [fetchedAt]. */
    fun state(detail: TargetDetail): TargetUiState = TargetUiState(
        targetId = detail.target.id,
        target = TargetDetailContent.of(detail),
        fetchedAt = fetchedAt
    )
}
