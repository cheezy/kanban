package com.stridelikeaboss.feature.now

import androidx.compose.runtime.Immutable
import com.stridelikeaboss.core.data.Decision
import com.stridelikeaboss.core.data.DecisionAction
import com.stridelikeaboss.core.data.DecisionDetail
import com.stridelikeaboss.core.data.DecisionSection
import com.stridelikeaboss.core.data.DecisionVerdict
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.AgentAvatarContent
import com.stridelikeaboss.core.designsystem.component.DecisionCardContent
import com.stridelikeaboss.core.designsystem.component.DecisionKind
import com.stridelikeaboss.core.designsystem.component.Priority
import com.stridelikeaboss.core.designsystem.component.Verdict
import com.stridelikeaboss.core.designsystem.component.VerdictSection
import com.stridelikeaboss.core.designsystem.component.VerdictState
import java.time.Duration
import java.time.Instant
import java.util.Locale

/**
 * One decision on the Now screen: the shared card's content, what the card
 * adds for its kind, and the buttons it shows. The buttons are the actions
 * section 6.3 of the design gives the kind, in the server's order, that the
 * card has what it needs for; approving and requesting changes happen on the
 * review screen, so no card shows them.
 */
@Immutable
internal data class NowCard(
    val id: String,
    val content: DecisionCardContent,
    val detail: NowCardDetail,
    val buttons: List<NowAction>,
    val taskId: Int?,
    val boardId: Int,
    val webUrl: String?,
    /** Whether the server offers to open the board, which the Ready card does as a whole. */
    val opensBacklog: Boolean
) {
    val kind: DecisionKind get() = content.kind

    /** The card's board on its Backlog column, which the Ready card opens. */
    val board: NowDestination get() = NowDestination.Backlog(boardId)

    /** The problem cards' buttons are the board's `.btn-small`; only the Review card's are full size. */
    val smallButtons: Boolean get() = detail !is NowCardDetail.Review

    /** The Ready card shows its chevron whenever the server offers its board, online or not. */
    val showsChevron: Boolean get() = opensBacklog

    /** Whether the whole card opens its review: only the Review card, the one given Open review, and only online. */
    fun opensReview(isOffline: Boolean): Boolean = NowAction.OPEN_REVIEW in buttons && !isOffline

    /** Whether the whole card opens its board: only the Ready card does, and only online. */
    fun opensBoard(isOffline: Boolean): Boolean = opensBacklog && !isOffline

    /** Whether the card draws its row of buttons: only when the server allows one of them. */
    val showsButtons: Boolean get() = buttons.isNotEmpty()

    /**
     * Whether [action]'s button can be tapped: only online, not while the
     * card's move is on its way, and only when Now does it or has somewhere
     * to take it.
     */
    fun canTap(action: NowAction, isOffline: Boolean, moving: Boolean = false): Boolean =
        !isOffline && !moving && (action.staysOnNow || destination(action) != null)

    /** Whether the card says it needs a connection: offline, when it has something to open. */
    fun needsConnection(isOffline: Boolean): Boolean = isOffline && (showsButtons || opensBacklog)

    /** Where [action] goes, or null when it stays on Now, as a reply, a move or the attempt does. */
    fun destination(action: NowAction): NowDestination? = when (action) {
        NowAction.OPEN_REVIEW -> taskId?.let(NowDestination::Review)
        NowAction.OPEN_ON_WEB -> webUrl?.let { url -> NowDestination.Web(WebLink.of(url)) }
        NowAction.REPLY, NowAction.MOVE_TO_BACKLOG, NowAction.VIEW_ATTEMPT -> null
    }

    companion object {
        /** The card for [decision], with how long it has waited at [now]. */
        fun of(decision: Decision, now: Instant): NowCard {
            val kind = kindOf(decision.detail)
            val review = decision.detail as? DecisionDetail.Review
            val agent = decision.agent?.let { name -> AgentAvatarContent(name) }
            val actions = decision.actions.mapNotNull(::actionOf)
            val card = NowCard(
                id = decision.id,
                content = DecisionCardContent(
                    kind = kind,
                    identifier = decision.identifier.orEmpty(),
                    title = decision.title.orEmpty(),
                    priority = Priority.fromApi(decision.priority),
                    holdsUp = decision.holdsUp ?: 0,
                    // A review names its agent on its own row; the other kinds
                    // say it in their own sentence or quote.
                    agent = agent.takeIf { kind == DecisionKind.Review },
                    issue = review?.firstFailedNote,
                    verdicts = review?.verdicts.orEmpty().map(::verdictOf),
                    waited = decision.since?.let { since -> Duration.between(since, now) }
                ),
                detail = detailOf(decision, agent),
                buttons = emptyList(),
                taskId = decision.taskId,
                boardId = decision.boardId,
                webUrl = decision.webUrl,
                opensBacklog = DecisionAction.OPEN_BACKLOG in decision.actions
            )
            val allowed = BUTTONS.getValue(kind)
            return card.copy(buttons = actions.filter { action -> action in allowed && card.canPerform(action) })
        }

        private val BUTTONS: Map<DecisionKind, Set<NowAction>> = mapOf(
            DecisionKind.Review to setOf(NowAction.OPEN_REVIEW, NowAction.OPEN_ON_WEB),
            DecisionKind.Released to setOf(NowAction.REPLY, NowAction.MOVE_TO_BACKLOG),
            DecisionKind.ClaimExpired to setOf(NowAction.MOVE_TO_BACKLOG, NowAction.OPEN_ON_WEB),
            DecisionKind.HookFailed to setOf(NowAction.VIEW_ATTEMPT, NowAction.OPEN_ON_WEB),
            DecisionKind.ReadyEmpty to emptySet()
        )

        private fun kindOf(detail: DecisionDetail): DecisionKind = when (detail) {
            is DecisionDetail.Review -> DecisionKind.Review
            is DecisionDetail.Released -> DecisionKind.Released
            is DecisionDetail.ClaimExpired -> DecisionKind.ClaimExpired
            is DecisionDetail.HookFailed -> DecisionKind.HookFailed
            is DecisionDetail.ReadyEmpty -> DecisionKind.ReadyEmpty
        }

        private fun detailOf(decision: Decision, agent: AgentAvatarContent?): NowCardDetail =
            when (val detail = decision.detail) {
                is DecisionDetail.Review -> NowCardDetail.Review

                is DecisionDetail.Released -> NowCardDetail.Released(detail.reason, agent)

                is DecisionDetail.ClaimExpired -> NowCardDetail.ClaimExpired(holderOf(decision.agent, detail))

                is DecisionDetail.HookFailed -> NowCardDetail.HookFailed(exitOf(detail))

                is DecisionDetail.ReadyEmpty ->
                    NowCardDetail.ReadyEmpty(decision.boardName, detail.idleAgents, detail.backlogCount)
            }

        /** The agent and the whole minutes, rounded, it held the claim; null without both times or when they run backwards. */
        private fun holderOf(agent: String?, claim: DecisionDetail.ClaimExpired): ClaimHolder? {
            val claimedAt = claim.claimedAt ?: return null
            val expiredAt = claim.expiredAt ?: return null
            if (agent == null || expiredAt.isBefore(claimedAt)) return null
            val seconds = Duration.between(claimedAt, expiredAt).seconds
            return ClaimHolder(agent, ((seconds + SECONDS_PER_MINUTE / 2) / SECONDS_PER_MINUTE).toInt())
        }

        private fun exitOf(hook: DecisionDetail.HookFailed): HookExit? {
            val code = hook.exitCode ?: return null
            val duration = hook.duration ?: return null
            return HookExit(code.toString(), duration)
        }

        private fun actionOf(action: DecisionAction): NowAction? = when (action) {
            DecisionAction.OPEN_REVIEW -> NowAction.OPEN_REVIEW

            DecisionAction.OPEN_ON_WEB -> NowAction.OPEN_ON_WEB

            DecisionAction.REPLY -> NowAction.REPLY

            DecisionAction.MOVE_TO_BACKLOG -> NowAction.MOVE_TO_BACKLOG

            DecisionAction.VIEW_ATTEMPT -> NowAction.VIEW_ATTEMPT

            // The Ready card opens its board as a whole, and approving and
            // requesting changes happen on the review screen.
            DecisionAction.OPEN_BACKLOG, DecisionAction.APPROVE, DecisionAction.REQUEST_CHANGES -> null
        }

        private fun verdictOf(verdict: DecisionVerdict): Verdict = Verdict(
            section = when (verdict.section) {
                DecisionSection.ACCEPTANCE_CRITERIA -> VerdictSection.AcceptanceCriteria
                DecisionSection.TESTING_STRATEGY -> VerdictSection.TestingStrategy
                DecisionSection.PATTERNS -> VerdictSection.Patterns
                DecisionSection.SECURITY_CONSIDERATIONS -> VerdictSection.SecurityConsiderations
            },
            state = when (verdict.passed) {
                true -> VerdictState.Passed
                false -> VerdictState.Failed
                null -> VerdictState.NotAssessed
            }
        )

        private const val SECONDS_PER_MINUTE = 60L
    }

    /** Whether the card has what [action] needs: a task for the task's actions, a Stride page for the web. */
    private fun canPerform(action: NowAction): Boolean = when (action) {
        NowAction.OPEN_REVIEW, NowAction.REPLY, NowAction.MOVE_TO_BACKLOG, NowAction.VIEW_ATTEMPT -> taskId != null
        NowAction.OPEN_ON_WEB -> webUrl != null
    }
}

/** What a card shows for its kind besides the shared parts. */
@Immutable
internal sealed interface NowCardDetail {
    data object Review : NowCardDetail

    /** The agent's [reason], quoted after its avatar. */
    data class Released(val reason: String?, val agent: AgentAvatarContent?) : NowCardDetail {
        /** The quote, or null when the agent gave no reason, and the card shows no quote. */
        val quote: NowText? get() = reason?.let { text -> NowText(DesignR.string.now_released_reason, listOf(text)) }
    }

    /** Who held the claim and for how long, or null when the server left either out. */
    data class ClaimExpired(val holder: ClaimHolder?) : NowCardDetail {
        /** The sentence names the agent and its minutes only when the server sent both. */
        val sentence: NowText
            get() = holder?.let { held ->
                NowText(
                    DesignR.plurals.now_claim_expired_agent,
                    listOf(held.agent, held.minutes),
                    quantity = held.minutes,
                    emphasis = held.agent
                )
            } ?: NowText(DesignR.string.now_claim_expired)
    }

    /** The hook's exit code and how long it ran, or null when the server left either out. */
    data class HookFailed(val exit: HookExit?) : NowCardDetail {
        /** The sentence gives the exit code and the time, in [locale]'s units, only when the server sent both. */
        fun sentence(locale: Locale): NowText = exit?.let { failed ->
            NowText(
                DesignR.string.now_hook_failed_exit,
                listOf(failed.code, HookDuration.text(failed.duration, locale))
            )
        } ?: NowText(DesignR.string.now_hook_failed)
    }

    data class ReadyEmpty(val board: String, val idleAgents: Int, val backlogCount: Int) : NowCardDetail
}

internal data class ClaimHolder(val agent: String, val minutes: Int)

/** An exit code as the server sent it, never grouped by the locale. */
internal data class HookExit(val code: String, val duration: Duration)

/** A button a Now card shows. */
internal enum class NowAction {
    OPEN_REVIEW,
    REPLY,
    MOVE_TO_BACKLOG,
    VIEW_ATTEMPT,
    OPEN_ON_WEB;

    /** Only opening a review is a card's main step. */
    val isPrimary: Boolean get() = this == OPEN_REVIEW

    /** A reply, a move and the attempt happen on Now, in a sheet or in place. */
    val staysOnNow: Boolean get() = this == REPLY || this == MOVE_TO_BACKLOG || this == VIEW_ATTEMPT
}
