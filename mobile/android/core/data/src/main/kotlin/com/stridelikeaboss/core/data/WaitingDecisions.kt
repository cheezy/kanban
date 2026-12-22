package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.DecisionItem
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import java.time.Instant

/**
 * The cached decisions as the home screen may show them: [waiting] is the
 * server's count, and an item carries no title, agent or board name, since a
 * launcher shows a widget to whoever holds the phone.
 */
public data class WaitingDecisions(val waiting: Int, val items: List<WaitingDecision>, val fetchedAt: Instant)

/**
 * One waiting decision by its ids: [kind] is the API's name for it, and
 * [taskId] is the goal's id for a failed goal hook.
 */
public data class WaitingDecision(
    val kind: String,
    val identifier: String?,
    val taskId: Int?,
    val boardId: Int,
    val holdsUp: Int
)

/**
 * The decisions Now last cached, without asking the server, or null when
 * nothing is cached.
 *
 * @throws CacheException.Unavailable when the database cannot be used just now.
 */
public suspend fun Cache.waitingDecisions(): WaitingDecisions? =
    cached(CacheKey.decisions)?.let { kept -> kept.value.toWaiting(kept.fetchedAt) }

private fun DecisionListResponse.toWaiting(fetchedAt: Instant): WaitingDecisions = WaitingDecisions(
    waiting = data.summary.waiting.coerceAtLeast(0),
    items = data.items
        .filterNot { item -> item.kind == DecisionItem.Kind.unknown_default_open_api }
        .map { item ->
            WaitingDecision(
                kind = item.kind.value,
                identifier = item.summary.identifier,
                taskId = item.taskId,
                boardId = item.boardId,
                holdsUp = (item.holdsUp ?: 0).coerceAtLeast(0)
            )
        },
    fetchedAt = fetchedAt
)

/** The API's name for this detail's kind, as a [WaitingDecision] carries it. */
public val DecisionDetail.kind: String
    get() = when (this) {
        is DecisionDetail.Review -> DecisionItem.Kind.review
        is DecisionDetail.Released -> DecisionItem.Kind.released
        is DecisionDetail.ClaimExpired -> DecisionItem.Kind.claim_expired
        is DecisionDetail.HookFailed -> DecisionItem.Kind.hook_failed
        is DecisionDetail.ReadyEmpty -> DecisionItem.Kind.ready_empty
    }.value
