package com.stridelikeaboss.core.data

import java.time.Instant
import java.time.LocalDate

/**
 * A target the person can see, as the Targets list shows it. [status] is the
 * server's own word for where it stands, never one the app works out, and
 * [canOpen] is null from a server that does not say.
 */
public data class Target(
    val id: Int,
    val name: String,
    val status: String,
    val due: LocalDate,
    val estimate: LocalDate?,
    val goalCount: Int,
    val completed: Int,
    val total: Int,
    val owner: Boolean,
    val canOpen: Boolean?,
    val archived: Boolean
)

/** The targets the cache kept and when they were fetched. */
public data class CachedTargets(val targets: List<Target>, val fetchedAt: Instant)
