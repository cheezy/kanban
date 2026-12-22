package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.MeGoal
import com.stridelikeaboss.core.network.generated.models.MeTarget
import com.stridelikeaboss.core.network.generated.models.MeTargetDetailResponse
import com.stridelikeaboss.core.network.generated.models.MeTargetListResponse
import com.stridelikeaboss.core.network.generated.models.MeTargetRisk
import com.stridelikeaboss.core.network.generated.models.MeTargetStalledAgent
import com.stridelikeaboss.core.network.generated.models.MeTargetStalledGoal

/** The targets in the server's order; public for a debug build's stub, which maps the same fixtures. */
public fun MeTargetListResponse.toTargets(): List<Target> = data.targets.map { target -> target.toTarget() }

/** One target with its goals in the server's order; public for a debug build's stub, as [toTargets] is. */
public fun MeTargetDetailResponse.toTargetDetail(): TargetDetail = TargetDetail(
    target = data.target.toTarget(),
    goals = data.goals.map { goal -> goal.toTargetGoal() },
    risk = data.risk?.toRisk()
)

/** A count below 0 reads as 0, as the agents' counts do. */
private fun MeTarget.toTarget(): Target = Target(
    id = id,
    name = name,
    status = status.value,
    due = targetDate,
    estimate = estimatedCompletionDate,
    goalCount = goalCount.coerceAtLeast(0),
    completed = completed.coerceAtLeast(0),
    total = total.coerceAtLeast(0),
    owner = owner,
    canOpen = canOpen,
    archived = archivedAt != null
)

private fun MeGoal.toTargetGoal(): TargetGoal = TargetGoal(
    id = id,
    identifier = identifier,
    title = title,
    board = board.name,
    completed = status == MeGoal.Status.completed,
    counts = counts.toCounts(),
    waitingOnYou = waitingOnYou.coerceAtLeast(0),
    hookFailed = hookFailed
)

private fun MeTargetRisk.toRisk(): TargetRisk = TargetRisk(
    slip = slipped?.let { slip -> TargetSlip(slip.estimate, slip.targetDate) },
    stalled = stalled.map { goal -> goal.toStalledGoal() }
)

private fun MeTargetStalledGoal.toStalledGoal(): StalledGoal = StalledGoal(
    id = id,
    identifier = identifier,
    title = title,
    agents = agents.map { agent -> StalledAgent(agent.name, agent.reasons.mapNotNull { reason -> reason.toReason() }) }
)

private fun MeTargetStalledAgent.Reasons.toReason(): StallReason? = when (this) {
    MeTargetStalledAgent.Reasons.stuck -> StallReason.STUCK
    MeTargetStalledAgent.Reasons.dormant -> StallReason.DORMANT
    MeTargetStalledAgent.Reasons.unknown_default_open_api -> null
}
