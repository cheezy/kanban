package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.MeTarget
import com.stridelikeaboss.core.network.generated.models.MeTargetListResponse

/** The targets in the server's order; public for a debug build's stub, which maps the same fixtures. */
public fun MeTargetListResponse.toTargets(): List<Target> = data.targets.map { target -> target.toTarget() }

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
