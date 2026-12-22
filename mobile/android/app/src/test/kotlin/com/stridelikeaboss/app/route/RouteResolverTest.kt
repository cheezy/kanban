package com.stridelikeaboss.app.route

import com.stridelikeaboss.app.Destination
import com.stridelikeaboss.app.ShellRoute
import com.stridelikeaboss.core.data.CachedInbox
import com.stridelikeaboss.core.data.CachedReview
import com.stridelikeaboss.core.data.Decision
import com.stridelikeaboss.core.data.DecisionCounts
import com.stridelikeaboss.core.data.DecisionDetail
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.DecisionInbox
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.DecisionSource
import com.stridelikeaboss.core.data.Review
import com.stridelikeaboss.core.data.ReviewLoad
import com.stridelikeaboss.core.data.ReviewSource
import com.stridelikeaboss.core.push.DecisionPush
import com.stridelikeaboss.feature.boards.TaskTarget
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

/** Where a route leads after its check with the server (section 6.20 of the design). */
class RouteResolverTest {
    private val decisions = FakeDecisionList()
    private val reviews = FakeReviews()
    private val resolver = RouteResolver({ decisions }, { reviews })

    @Test
    fun `a route to Now asks the server nothing`() = runTest {
        assertEquals(RouteDestination.Now(), resolver.destination(Route.Now()))
        assertEquals(0, decisions.loads)
    }

    @Test
    fun `a review still waiting opens on Review`() = runTest {
        assertEquals(
            RouteDestination.Screen(ShellRoute.Review(TASK), Destination.REVIEW),
            resolver.destination(Route.Review(TASK, BOARD))
        )
        assertEquals(listOf(TASK), reviews.asked)
    }

    @Test
    fun `a review decided meanwhile opens the task as already decided`() = runTest {
        reviews.answer = ReviewLoad.Gone

        assertEquals(
            task(TaskTarget(TASK, boardId = BOARD, reviewDecided = true)),
            resolver.destination(Route.Review(TASK, BOARD))
        )
    }

    @Test
    fun `a review the server could not check opens the review`() = runTest {
        reviews.answer = ReviewLoad.Failed(DecisionError.UNREACHABLE)

        assertEquals(
            RouteDestination.Screen(ShellRoute.Review(TASK), Destination.REVIEW),
            resolver.destination(Route.Review(TASK, BOARD))
        )
    }

    @Test
    fun `a released task still waiting opens Now at its card`() = runTest {
        decisions.items = listOf(decision("released-1", DecisionDetail.Released(null)))

        assertEquals(RouteDestination.Now("released-1"), resolver.destination(card(DecisionPush.RELEASED)))
    }

    @Test
    fun `an expired claim still waiting opens Now at its card`() = runTest {
        decisions.items = listOf(decision("claim-1", DecisionDetail.ClaimExpired(null, null)))

        assertEquals(RouteDestination.Now("claim-1"), resolver.destination(card(DecisionPush.CLAIM_EXPIRED)))
    }

    @Test
    fun `a failed goal hook still waiting opens Now at the goal's card`() = runTest {
        decisions.items = listOf(decision("hook-1", DecisionDetail.HookFailed(1, null)))

        assertEquals(RouteDestination.Now("hook-1"), resolver.destination(card(DecisionPush.HOOK_FAILED)))
    }

    @Test
    fun `a card of another kind for the same task is not the one asked for`() = runTest {
        decisions.items = listOf(decision("claim-1", DecisionDetail.ClaimExpired(null, null)))

        assertEquals(task(TaskTarget(TASK, boardId = BOARD)), resolver.destination(card(DecisionPush.RELEASED)))
    }

    @Test
    fun `a card of the same kind for another task is not the one asked for`() = runTest {
        decisions.items = listOf(decision("released-2", DecisionDetail.Released(null)).copy(taskId = TASK + 1))

        assertEquals(task(TaskTarget(TASK, boardId = BOARD)), resolver.destination(card(DecisionPush.RELEASED)))
    }

    @Test
    fun `an expired claim cleared meanwhile opens the task`() = runTest {
        assertEquals(task(TaskTarget(TASK, boardId = BOARD)), resolver.destination(card(DecisionPush.CLAIM_EXPIRED)))
    }

    @Test
    fun `a goal hook cleared meanwhile opens the goal`() = runTest {
        assertEquals(
            RouteDestination.Screen(ShellRoute.Goal(TASK), Destination.AGENTS),
            resolver.destination(card(DecisionPush.HOOK_FAILED))
        )
    }

    @Test
    fun `a cleared card with no board opens Now`() = runTest {
        assertEquals(
            RouteDestination.Now(),
            resolver.destination(Route.Now(NowCardRef(DecisionPush.RELEASED, TASK, boardId = null)))
        )
    }

    @Test
    fun `a list the server could not send opens Now at no card`() = runTest {
        decisions.answer = DecisionLoad.Failed(DecisionError.UNREACHABLE)

        assertEquals(RouteDestination.Now(), resolver.destination(card(DecisionPush.RELEASED)))
    }

    @Test
    fun `a check of the list says it was not shown, so it is not cached`() = runTest {
        resolver.destination(card(DecisionPush.RELEASED))

        assertEquals(listOf(false), decisions.shown)
    }

    private fun card(decision: DecisionPush) = Route.Now(NowCardRef(decision, TASK, BOARD))

    private fun task(target: TaskTarget) = RouteDestination.Screen(ShellRoute.Task(target), Destination.BOARDS)

    private fun decision(id: String, detail: DecisionDetail) = Decision(
        id = id,
        since = null,
        taskId = TASK,
        boardId = BOARD,
        boardName = "Stride Development",
        identifier = "W2701",
        title = null,
        priority = null,
        agent = null,
        holdsUp = null,
        actions = emptyList(),
        webUrl = null,
        detail = detail
    )

    private class FakeDecisionList : DecisionSource {
        var items = emptyList<Decision>()
        var answer: DecisionLoad = DecisionLoad.Loaded
        val shown = mutableListOf<Boolean>()
        var loads = 0

        override suspend fun load(show: (DecisionInbox, Instant) -> Boolean): DecisionLoad {
            loads += 1
            if (answer == DecisionLoad.Loaded) {
                shown += show(DecisionInbox(items, DecisionCounts(items.size, 0, 0)), Instant.EPOCH)
            }
            return answer
        }

        override suspend fun cached(): CachedInbox? = null

        override fun live(): Flow<DecisionInbox> = emptyFlow()

        override fun reconnects(): Flow<Unit> = emptyFlow()

        override fun online(): Flow<Boolean> = flowOf(true)
    }

    private class FakeReviews : ReviewSource {
        var answer: ReviewLoad = ReviewLoad.Loaded
        val asked = mutableListOf<Int>()

        override suspend fun load(taskId: Int, show: (Review, Instant) -> Boolean): ReviewLoad {
            asked += taskId
            return answer
        }

        override suspend fun cached(taskId: Int): CachedReview? = null

        override fun online(): Flow<Boolean> = flowOf(true)
    }

    private companion object {
        const val TASK = 2701
        const val BOARD = 12
    }
}
