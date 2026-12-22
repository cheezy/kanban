package com.stridelikeaboss.core.data

import java.time.Instant
import java.time.LocalDate

/** One target the person may view, with its member goals and the server's reason it is at risk, if it gave one. */
public data class TargetDetail(val target: Target, val goals: List<TargetGoal>, val risk: TargetRisk?)

/** A member goal of a target; [completed] is the server's word, never worked out from the [counts]. */
public data class TargetGoal(
    val id: Int,
    val identifier: String,
    val title: String,
    val board: String,
    val completed: Boolean,
    val counts: AgentGoalCounts,
    val waitingOnYou: Int,
    val hookFailed: Boolean
)

/** Why a target is at risk: its estimate slipped past its date, or goals stalled, or both. */
public data class TargetRisk(val slip: TargetSlip?, val stalled: List<StalledGoal>)

/** The estimated finish that lies after the target date. */
public data class TargetSlip(val estimate: LocalDate, val targetDate: LocalDate)

/** A member goal that agents stall. */
public data class StalledGoal(val id: Int, val identifier: String, val title: String, val agents: List<StalledAgent>)

/** An agent that stalls a goal, and why, with a reason this app does not know left out. */
public data class StalledAgent(val name: String, val reasons: List<StallReason>)

/** Why the server says an agent stalls a goal. */
public enum class StallReason {
    STUCK,
    DORMANT
}

/** The target the cache kept and when it was fetched. */
public data class CachedTarget(val detail: TargetDetail, val fetchedAt: Instant)
