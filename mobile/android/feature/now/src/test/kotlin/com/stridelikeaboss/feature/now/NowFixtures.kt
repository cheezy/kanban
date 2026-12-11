package com.stridelikeaboss.feature.now

import com.stridelikeaboss.core.data.CachedInbox
import com.stridelikeaboss.core.data.Decision
import com.stridelikeaboss.core.data.DecisionAction
import com.stridelikeaboss.core.data.DecisionCounts
import com.stridelikeaboss.core.data.DecisionDetail
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.DecisionInbox
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSection
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.DecisionVerdict
import com.stridelikeaboss.core.data.HookAttempt
import com.stridelikeaboss.core.data.TaskActionOutcome
import com.stridelikeaboss.core.data.TaskActions
import java.time.Clock
import java.time.Duration
import java.time.Instant
import java.time.ZoneOffset
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow

internal val NOW: Instant = Instant.parse("2026-12-11T10:00:00Z")
internal val FIXED_CLOCK: Clock = Clock.fixed(NOW, ZoneOffset.UTC)

/** The five cards of the AndroidMain board, in its order. */
internal object NowDecisions {
    val review = Decision(
        id = "review-2701",
        since = NOW.minus(Duration.ofMinutes(2)),
        taskId = 2701,
        boardId = 7,
        boardName = "Billing",
        identifier = "W2701",
        title = "Add seat count to org admin page",
        priority = "critical",
        agent = "Claude",
        holdsUp = 3,
        actions = listOf(
            DecisionAction.OPEN_REVIEW,
            DecisionAction.APPROVE,
            DecisionAction.REQUEST_CHANGES,
            DecisionAction.OPEN_ON_WEB
        ),
        webUrl = "https://www.stridelikeaboss.com/boards/7/tasks/2701",
        detail = DecisionDetail.Review(
            verdicts = listOf(
                DecisionVerdict(DecisionSection.ACCEPTANCE_CRITERIA, true),
                DecisionVerdict(DecisionSection.TESTING_STRATEGY, true),
                DecisionVerdict(DecisionSection.PATTERNS, false),
                DecisionVerdict(DecisionSection.SECURITY_CONSIDERATIONS, true)
            ),
            firstFailedNote = "The member query sits in the LiveView, not the Organizations context."
        )
    )

    val claimExpired = Decision(
        id = "claim-2702",
        since = NOW.minus(Duration.ofMinutes(9)),
        taskId = 2702,
        boardId = 7,
        boardName = "Billing",
        identifier = "W2702",
        title = "Show seat usage on the billing page",
        priority = "high",
        agent = "Codex",
        holdsUp = 2,
        actions = listOf(DecisionAction.MOVE_TO_BACKLOG, DecisionAction.OPEN_ON_WEB),
        webUrl = "https://www.stridelikeaboss.com/boards/7/tasks/2702",
        detail = DecisionDetail.ClaimExpired(
            claimedAt = NOW.minus(Duration.ofMinutes(70)),
            expiredAt = NOW.minus(Duration.ofMinutes(10))
        )
    )

    val hookFailed = Decision(
        id = "hook-509",
        since = NOW.minus(Duration.ofMinutes(14)),
        taskId = 509,
        boardId = 7,
        boardName = "Billing",
        identifier = "G509",
        title = "Audit log signing",
        priority = "critical",
        agent = null,
        holdsUp = 1,
        actions = listOf(DecisionAction.VIEW_ATTEMPT, DecisionAction.OPEN_ON_WEB),
        webUrl = "https://www.stridelikeaboss.com/boards/7/tasks/509",
        detail = DecisionDetail.HookFailed(exitCode = 1, duration = Duration.ofSeconds(48))
    )

    val released = Decision(
        id = "released-2688",
        since = NOW.minus(Duration.ofHours(1)),
        taskId = 2688,
        boardId = 7,
        boardName = "Billing",
        identifier = "W2688",
        title = "Convert invoice totals to board currency",
        priority = "medium",
        agent = "Codex",
        holdsUp = null,
        actions = listOf(DecisionAction.REPLY, DecisionAction.MOVE_TO_BACKLOG),
        webUrl = null,
        detail = DecisionDetail.Released("Needs a decision: USD everywhere, or each board's own currency?")
    )

    val readyEmpty = Decision(
        id = "ready-12",
        since = null,
        taskId = null,
        boardId = 12,
        boardName = "Sales",
        identifier = null,
        title = null,
        priority = null,
        agent = null,
        holdsUp = null,
        actions = listOf(DecisionAction.OPEN_BACKLOG),
        webUrl = null,
        detail = DecisionDetail.ReadyEmpty(idleAgents = 1, backlogCount = 5)
    )

    val all: List<Decision> = listOf(review, claimExpired, hookFailed, released, readyEmpty)

    val counts = DecisionCounts(waiting = 5, heldUp = 6, agentsWorking = 3)

    fun inbox(items: List<Decision> = all, counts: DecisionCounts = this.counts): DecisionInbox =
        DecisionInbox(items, counts)
}

/** A [DecisionSource] whose answers, pushes, reconnects and network a test drives. */
internal class FakeDecisions : DecisionSource {
    var loads = 0
        private set

    /** What each load answers; a test swaps it to hold an answer back or fail. */
    var answer: suspend () -> Answer = { Answer.Inbox(NowDecisions.inbox(), NOW) }

    /** Whether each answer handed to the screen was shown. */
    val shown = mutableListOf<Boolean>()
    var saved: CachedInbox? = null
    val pushes = MutableSharedFlow<DecisionInbox>()
    val reconnected = MutableSharedFlow<Unit>()
    val network = MutableStateFlow(true)

    override suspend fun load(show: (DecisionInbox, Instant) -> Boolean): DecisionLoad {
        loads += 1
        return when (val next = answer()) {
            is Answer.Inbox -> {
                shown += show(next.inbox, next.fetchedAt)
                DecisionLoad.Loaded
            }

            is Answer.Fail -> DecisionLoad.Failed(next.error)
        }
    }

    /** When set, a read of the saved list waits for it, so a test can sign out meanwhile. */
    var reading: CompletableDeferred<Unit>? = null

    override suspend fun cached(): CachedInbox? {
        reading?.await()
        return saved
    }

    override fun live(): Flow<DecisionInbox> = pushes

    override fun reconnects(): Flow<Unit> = reconnected

    override fun online(): Flow<Boolean> = network

    /** Holds the next load's answer until the test sends one through the returned gate. */
    fun holdNext(): CompletableDeferred<Answer> {
        val gate = CompletableDeferred<Answer>()
        answer = { gate.await() }
        return gate
    }

    sealed interface Answer {
        data class Inbox(val inbox: DecisionInbox, val fetchedAt: Instant) : Answer

        data class Fail(val error: DecisionError) : Answer
    }
}

/** A [TaskActions] that records what it was asked and answers as the test says, or waits for a gate. */
internal class FakeTaskActions : TaskActions {
    val moves = mutableListOf<Int>()
    val replies = mutableListOf<Pair<Int, String>>()
    val attempts = mutableListOf<Int>()

    var moveAnswer: suspend () -> TaskActionOutcome = { TaskActionOutcome.DONE }
    var replyAnswer: suspend () -> TaskActionOutcome = { TaskActionOutcome.DONE }
    var attemptAnswer: suspend () -> HookAttempt = { HookAttempt.Reported(0, Duration.ofSeconds(84)) }

    override suspend fun moveToBacklog(taskId: Int): TaskActionOutcome {
        moves += taskId
        return moveAnswer()
    }

    override suspend fun reply(taskId: Int, content: String): TaskActionOutcome {
        replies += taskId to content
        return replyAnswer()
    }

    override suspend fun lastAttempt(goalId: Int): HookAttempt {
        attempts += goalId
        return attemptAnswer()
    }

    /** Holds the next move's answer until the test sends one through the returned gate. */
    fun holdMove(): CompletableDeferred<TaskActionOutcome> {
        val gate = CompletableDeferred<TaskActionOutcome>()
        moveAnswer = { gate.await() }
        return gate
    }

    /** Holds the next reply's answer until the test sends one through the returned gate. */
    fun holdReply(): CompletableDeferred<TaskActionOutcome> {
        val gate = CompletableDeferred<TaskActionOutcome>()
        replyAnswer = { gate.await() }
        return gate
    }
}
