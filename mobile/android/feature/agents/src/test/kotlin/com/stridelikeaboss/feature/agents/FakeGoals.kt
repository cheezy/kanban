package com.stridelikeaboss.feature.agents

import com.stridelikeaboss.core.data.AgentGoalCounts
import com.stridelikeaboss.core.data.CachedGoalPage
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.GoalFilterCounts
import com.stridelikeaboss.core.data.GoalListSource
import com.stridelikeaboss.core.data.GoalPage
import com.stridelikeaboss.core.data.GoalsFilter
import com.stridelikeaboss.core.data.ListedGoal
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/** A [GoalListSource] the test answers by hand: each page of each filter, the saved pages and the network. */
internal class FakeGoals : GoalListSource {
    /** The filter and page of each load, in order. */
    val asked = mutableListOf<Pair<GoalsFilter, Int>>()

    /** Whether the screen showed each answer, in order; the repository caches only a first page it showed. */
    val shown = mutableListOf<Boolean>()

    /** What each load answers; a test swaps it to page, hold an answer back or fail. */
    var answer: suspend (GoalsFilter, Int) -> Answer = { filter, _ -> Answer.Page(Goals.page(filter)) }

    val saved = mutableMapOf<GoalsFilter, CachedGoalPage>()

    /** Holds [cached] back until completed, when set. */
    var savedGate: CompletableDeferred<Unit>? = null

    val network = MutableStateFlow(true)

    override suspend fun load(filter: GoalsFilter, page: Int, show: (GoalPage, Instant) -> Boolean): DecisionLoad {
        asked += filter to page
        return when (val next = answer(filter, page)) {
            is Answer.Page -> {
                shown += show(next.page, next.fetchedAt)
                DecisionLoad.Loaded
            }

            is Answer.Fail -> DecisionLoad.Failed(next.error)
        }
    }

    override suspend fun cached(filter: GoalsFilter): CachedGoalPage? {
        savedGate?.await()
        return saved[filter]
    }

    override fun online(): Flow<Boolean> = network

    /** Holds the next loads' answer until the test sends one through the returned gate. */
    fun holdNext(): CompletableDeferred<Answer> {
        val gate = CompletableDeferred<Answer>()
        answer = { _, _ -> gate.await() }
        return gate
    }

    /** Answers every load of page n with the nth of [pages]. */
    fun page(vararg pages: GoalPage) {
        answer = { _, page -> Answer.Page(pages[page - 1]) }
    }

    fun fail() {
        answer = { _, _ -> Answer.Fail(DecisionError.UNREACHABLE) }
    }

    sealed interface Answer {
        data class Page(val page: GoalPage, val fetchedAt: Instant = Goals.fetchedAt) : Answer

        data class Fail(val error: DecisionError) : Answer
    }
}

/** The Goals board's list, as the contract can carry it, at a fixed minute. */
internal object Goals {
    val fetchedAt: Instant = Instant.parse("2026-12-17T14:00:00Z")

    val counts = GoalFilterCounts(open = 6, done = 14, noTarget = 2)

    val seats = ListedGoal(
        id = 512,
        identifier = "G512",
        title = "Add paid seats to organizations",
        board = "Platform",
        target = "Q1 launch",
        completed = false,
        counts = AgentGoalCounts(total = 9, completed = 4, doing = 2, review = 1, blocked = 0),
        waitingOnYou = 1,
        hookFailed = false
    )

    val webhooks = seats.copy(
        id = 498,
        identifier = "G498",
        title = "Retry failed webhooks",
        board = "Integrations",
        target = null,
        counts = AgentGoalCounts(total = 5, completed = 2, doing = 0, review = 0, blocked = 1),
        waitingOnYou = 0,
        hookFailed = true
    )

    /** A goal on another workspace's board with the identifier of [seats], which identifiers allow. */
    val twin = webhooks.copy(id = 77, identifier = seats.identifier, title = "Move the EU region", board = "Hosting")

    val docs = seats.copy(
        id = 471,
        identifier = "G471",
        title = "Refresh the API docs",
        board = "Docs",
        target = null,
        counts = AgentGoalCounts(total = 0, completed = 0, doing = 0, review = 0, blocked = 0),
        waitingOnYou = 0
    )

    val invites = seats.copy(
        id = 440,
        identifier = "G440",
        title = "Invite members by email",
        completed = true,
        counts = AgentGoalCounts(total = 3, completed = 3, doing = 0, review = 0, blocked = 0),
        waitingOnYou = 0
    )

    val open = listOf(seats, webhooks, docs)

    /** The one page of [goals] under a filter that matches as many. */
    fun page(goals: List<ListedGoal>, total: Int = goals.size, nextPage: Int? = null): GoalPage =
        GoalPage(goals = goals, counts = counts, total = total, nextPage = nextPage)

    /** What the server answers for [filter]. */
    fun page(filter: GoalsFilter): GoalPage = when (filter) {
        GoalsFilter.OPEN -> page(open)
        GoalsFilter.DONE -> page(listOf(invites))
        GoalsFilter.NO_TARGET -> page(listOf(webhooks, docs))
    }

    /** The side as its neighbours see it: only its count of [open] goals, null before its first answer. */
    fun counting(open: Int?): GoalsUiState = GoalsUiState(counts = open?.let { count -> counts.copy(open = count) })

    /** The side showing [goals] under [filter]. */
    fun state(
        goals: List<ListedGoal> = open,
        filter: GoalsFilter = GoalsFilter.OPEN,
        nextPage: Int? = null
    ): GoalsUiState = GoalsUiState(
        filter = filter,
        lists = mapOf(
            filter to GoalsFilterList(
                rows = goals.map(ListedGoalContent::of),
                total = goals.size,
                nextPage = nextPage,
                fetchedAt = fetchedAt,
                hasAnswer = true
            )
        ),
        counts = counts
    )
}
