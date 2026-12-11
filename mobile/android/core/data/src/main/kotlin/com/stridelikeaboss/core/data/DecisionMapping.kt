package com.stridelikeaboss.core.data

import com.stridelikeaboss.core.network.generated.models.DecisionClaimExpiredDetails
import com.stridelikeaboss.core.network.generated.models.DecisionHookFailedDetails
import com.stridelikeaboss.core.network.generated.models.DecisionItem
import com.stridelikeaboss.core.network.generated.models.DecisionList
import com.stridelikeaboss.core.network.generated.models.DecisionReadyEmptyDetails
import com.stridelikeaboss.core.network.generated.models.DecisionReleasedDetails
import com.stridelikeaboss.core.network.generated.models.DecisionReviewDetails
import com.stridelikeaboss.core.network.generated.models.DecisionVerdict.Section
import com.stridelikeaboss.core.network.generated.models.DecisionVerdict.Status
import com.stridelikeaboss.core.network.strideJson
import java.net.URI
import java.net.URISyntaxException
import java.time.DateTimeException
import java.time.Duration
import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.JsonObject

/**
 * The server's decisions as the app shows them, in the server's order. A kind
 * this app does not know is left out, and a link that is not a page of
 * [server], the origin the app signs in to, becomes null, so a card never
 * opens another site.
 */
public fun DecisionList.toInbox(server: String): DecisionInbox = DecisionInbox(
    items = items.mapNotNull { item -> item.toDecision(server) },
    counts = DecisionCounts(
        waiting = summary.waiting.coerceAtLeast(0),
        heldUp = summary.heldUp.coerceAtLeast(0),
        agentsWorking = summary.agentsWorking.coerceAtLeast(0)
    )
)

internal fun DecisionItem.toDecision(server: String): Decision? {
    val detail = detail() ?: return null
    return Decision(
        id = id,
        since = since?.toInstant(),
        taskId = taskId,
        boardId = boardId,
        boardName = summary.board.name,
        identifier = summary.identifier,
        title = summary.title,
        priority = summary.priority?.value,
        agent = summary.agent,
        holdsUp = holdsUp,
        actions = actions.mapNotNull(::action),
        webUrl = webUrl.takeIf { url -> isPageOf(url, server) },
        detail = detail
    )
}

private fun DecisionItem.detail(): DecisionDetail? = when (kind) {
    DecisionItem.Kind.review -> {
        val review = details.decodeOrNull(DecisionReviewDetails.serializer())
        DecisionDetail.Review(
            verdicts = review?.verdicts.orEmpty().mapNotNull { verdict ->
                section(verdict.section)?.let { section -> DecisionVerdict(section, passed(verdict.status)) }
            },
            firstFailedNote = review?.firstFailedNote
        )
    }

    DecisionItem.Kind.released ->
        DecisionDetail.Released(details.decodeOrNull(DecisionReleasedDetails.serializer())?.reason)

    DecisionItem.Kind.claim_expired -> {
        val claim = details.decodeOrNull(DecisionClaimExpiredDetails.serializer())
        DecisionDetail.ClaimExpired(claim?.claimedAt?.toInstant(), claim?.expiredAt?.toInstant())
    }

    DecisionItem.Kind.hook_failed -> {
        val hook = details.decodeOrNull(DecisionHookFailedDetails.serializer())
        DecisionDetail.HookFailed(hook?.exitCode, hook?.durationMs?.let { ms -> Duration.ofMillis(ms.toLong()) })
    }

    DecisionItem.Kind.ready_empty -> {
        val ready = details.decodeOrNull(DecisionReadyEmptyDetails.serializer())
        DecisionDetail.ReadyEmpty(
            idleAgents = (ready?.idleAgents ?: 0).coerceAtLeast(0),
            backlogCount = (ready?.backlogCount ?: 0).coerceAtLeast(0)
        )
    }

    DecisionItem.Kind.unknown_default_open_api -> null
}

// SerializationException is an IllegalArgumentException; a date the generated
// serializer cannot parse throws a DateTimeException of its own.
internal fun <T> JsonObject.decodeOrNull(serializer: KSerializer<T>): T? = try {
    strideJson.decodeFromJsonElement(serializer, this)
} catch (_: IllegalArgumentException) {
    null
} catch (_: DateTimeException) {
    null
}

private fun action(action: DecisionItem.Actions): DecisionAction? = when (action) {
    DecisionItem.Actions.open_review -> DecisionAction.OPEN_REVIEW
    DecisionItem.Actions.approve -> DecisionAction.APPROVE
    DecisionItem.Actions.request_changes -> DecisionAction.REQUEST_CHANGES
    DecisionItem.Actions.open_on_web -> DecisionAction.OPEN_ON_WEB
    DecisionItem.Actions.reply -> DecisionAction.REPLY
    DecisionItem.Actions.move_to_backlog -> DecisionAction.MOVE_TO_BACKLOG
    DecisionItem.Actions.view_attempt -> DecisionAction.VIEW_ATTEMPT
    DecisionItem.Actions.open_backlog -> DecisionAction.OPEN_BACKLOG
    DecisionItem.Actions.unknown_default_open_api -> null
}

private fun section(section: Section): DecisionSection? = when (section) {
    Section.acceptance_criteria -> DecisionSection.ACCEPTANCE_CRITERIA
    Section.testing_strategy -> DecisionSection.TESTING_STRATEGY
    Section.patterns -> DecisionSection.PATTERNS
    Section.security_considerations -> DecisionSection.SECURITY_CONSIDERATIONS
    Section.unknown_default_open_api -> null
}

private fun passed(status: Status?): Boolean? = when (status) {
    Status.passed -> true
    Status.failed -> false
    Status.not_assessed, Status.unknown_default_open_api, null -> null
}

/**
 * Whether [url] is a page of [server]: the same scheme and the same raw
 * authority, so a user part, another port or another host is refused, as
 * core:auth compares a callback.
 */
internal fun isPageOf(url: String, server: String): Boolean = try {
    val page = URI(url)
    val origin = URI(server)
    page.scheme != null &&
        page.scheme.equals(origin.scheme, ignoreCase = true) &&
        page.rawAuthority != null &&
        page.rawAuthority.equals(origin.rawAuthority, ignoreCase = true)
} catch (_: URISyntaxException) {
    false
}
