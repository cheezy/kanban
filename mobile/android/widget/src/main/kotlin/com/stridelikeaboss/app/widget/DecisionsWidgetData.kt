package com.stridelikeaboss.app.widget

import com.stridelikeaboss.core.data.WaitingDecision
import com.stridelikeaboss.core.data.WaitingDecisions
import com.stridelikeaboss.core.designsystem.component.DecisionKind
import com.stridelikeaboss.core.push.DecisionPush
import com.stridelikeaboss.core.push.RouteKeys
import java.time.Duration
import java.time.Instant

/**
 * What the widget has to show (design section 6.13). It keeps counts,
 * identifiers, kinds and tap keys, never a title, so nothing an Organization
 * hides reaches the home screen.
 */
internal sealed interface DecisionsWidgetData {
    /** No sign-in is stored. */
    data object SignedOut : DecisionsWidgetData

    /** Signed in, but the app has cached no list yet. */
    data object NotLoaded : DecisionsWidgetData

    /** The stores cannot be read just now, as before the first unlock, which is not signed out. */
    data object Unavailable : DecisionsWidgetData

    /**
     * The list the app last cached. [waiting] is the server's count, which can
     * be more than the list holds, and [age] is set once the list is stale.
     */
    data class Waiting(
        val waiting: Int,
        val reviews: Int,
        val problems: Int,
        val rows: List<DecisionsWidgetEntry>,
        val age: Duration?
    ) : DecisionsWidgetData

    companion object {
        /** How many decisions the medium widget lists. */
        const val ROW_LIMIT = 3

        /** How old a list may be before the widget says how old it is. */
        val STALE_AFTER: Duration = Duration.ofDays(1)

        /** The cached [list] as the widget shows it at [now]; a kind this build does not know is skipped. */
        fun of(list: WaitingDecisions, now: Instant): Waiting {
            val known = list.items.mapNotNull(DecisionsWidgetEntry::of)
            return Waiting(
                waiting = list.waiting.coerceAtLeast(0),
                reviews = known.count { entry -> entry.kind == DecisionKind.Review },
                problems = known.count { entry -> entry.kind.isProblem },
                rows = known.take(ROW_LIMIT),
                age = Duration.between(list.fetchedAt, now).takeIf { age -> age > STALE_AFTER }
            )
        }
    }
}

/** One decision on the medium widget; [identifier] is null for an empty Ready column, which is about a board. */
internal data class DecisionsWidgetEntry(
    val kind: DecisionKind,
    val identifier: String?,
    val holdsUp: Int,
    val tap: RouteKeys
) {
    companion object {
        /** A tap anywhere but on a row: a kind the route table opens Now for, as no push has it. */
        val OPEN_NOW = RouteKeys(kind = "now", taskId = null, boardId = null)

        fun of(item: WaitingDecision): DecisionsWidgetEntry? = DecisionKind.fromApi(item.kind)?.let { kind ->
            DecisionsWidgetEntry(kind, item.identifier, item.holdsUp, tap(item))
        }

        /** The keys of the decision's push, or Now for a decision with no push or no task. */
        private fun tap(item: WaitingDecision): RouteKeys {
            val push = DecisionPush.ofDecision(item.kind)
            return if (push == null || item.taskId == null) {
                OPEN_NOW
            } else {
                RouteKeys(push.push, item.taskId, item.boardId)
            }
        }
    }
}
