package com.stridelikeaboss.core.data

import java.time.Duration
import java.time.Instant

/** The decisions waiting on the person, in the server's order, with the server's counts. */
public data class DecisionInbox(val items: List<Decision>, val counts: DecisionCounts)

/** How many decisions wait, how many tasks they hold up and how many agents work; never below 0. */
public data class DecisionCounts(val waiting: Int, val heldUp: Int, val agentsWorking: Int)

/**
 * One decision waiting on the person. The identifier, title, agent, board
 * name and the detail's text are the server's, shown as sent; [webUrl] is
 * null unless it is a page of the Stride server the app signs in to.
 */
public data class Decision(
    val id: String,
    val since: Instant?,
    val taskId: Int?,
    val boardId: Int,
    val boardName: String,
    val identifier: String?,
    val title: String?,
    val priority: String?,
    val agent: String?,
    val holdsUp: Int?,
    val actions: List<DecisionAction>,
    val webUrl: String?,
    val detail: DecisionDetail
)

/** What the server offers to do with a decision; an action this app does not know is left out. */
public enum class DecisionAction {
    OPEN_REVIEW,
    APPROVE,
    REQUEST_CHANGES,
    OPEN_ON_WEB,
    REPLY,
    MOVE_TO_BACKLOG,
    VIEW_ATTEMPT,
    OPEN_BACKLOG
}

/** Why a decision waits, with what its kind says about it. A detail that does not decode leaves its fields null. */
public sealed interface DecisionDetail {
    /** A review: the reviewer's verdicts and its first failed note. */
    public data class Review(val verdicts: List<DecisionVerdict>, val firstFailedNote: String?) : DecisionDetail

    /** An agent released the task, giving [reason]. */
    public data class Released(val reason: String?) : DecisionDetail

    /** The claim ran out with no update. */
    public data class ClaimExpired(val claimedAt: Instant?, val expiredAt: Instant?) : DecisionDetail

    /** A goal's `after_goal` hook failed. */
    public data class HookFailed(val exitCode: Int?, val duration: Duration?) : DecisionDetail

    /** A board's Ready column is empty while agents wait; both counts are 0 or more. */
    public data class ReadyEmpty(val idleAgents: Int, val backlogCount: Int) : DecisionDetail
}

/** A reviewer's verdict on a section; [passed] is null when the section was not assessed. */
public data class DecisionVerdict(val section: DecisionSection, val passed: Boolean?)

/** The task sections the review card shows a verdict for; a section this app does not know is left out. */
public enum class DecisionSection {
    ACCEPTANCE_CRITERIA,
    TESTING_STRATEGY,
    PATTERNS,
    SECURITY_CONSIDERATIONS
}
