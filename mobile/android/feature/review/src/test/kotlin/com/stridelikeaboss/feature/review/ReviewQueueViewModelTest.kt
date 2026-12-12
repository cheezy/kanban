package com.stridelikeaboss.feature.review

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.data.Cache
import com.stridelikeaboss.core.data.CachedReviewQueue
import com.stridelikeaboss.core.data.Connectivity
import com.stridelikeaboss.core.data.DecisionError
import com.stridelikeaboss.core.data.DecisionLoad
import com.stridelikeaboss.core.data.ReviewQueue
import com.stridelikeaboss.core.data.ReviewQueueRepository
import com.stridelikeaboss.core.data.ReviewQueueSource
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.component.Priority
import com.stridelikeaboss.core.designsystem.component.ReviewSizeLabel
import com.stridelikeaboss.core.designsystem.component.VerdictState
import com.stridelikeaboss.core.designsystem.component.WaitTone
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.models.ReviewQueueResponse
import com.stridelikeaboss.core.network.live.LiveState
import com.stridelikeaboss.core.network.live.LiveTopic
import com.stridelikeaboss.core.network.live.LiveUpdate
import com.stridelikeaboss.core.network.live.LiveUpdates
import dagger.Lazy
import java.time.Duration
import java.time.Instant
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** The queue's view model over a fake source, and over the real repository and cache where the cache is the point. */
@RunWith(AndroidJUnit4::class)
class ReviewQueueViewModelTest {
    // One scheduler for Main and the test body, so runTest drives the view model's scope.
    private val main = StandardTestDispatcher()
    private val source = FakeReviewQueue()
    private val viewModel = ReviewQueueViewModel(Lazy { source }, FIXED_CLOCK)
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val live = FakeLiveUpdates()
    private var executor: ExecutorService? = null

    private val state: ReviewQueueUiState get() = viewModel.uiState.value
    private val ids: List<Int> get() = state.rows.map { row -> row.taskId }

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
        executor?.shutdownNow()
    }

    @Test
    fun `rows keep the server's order and the header counts them`() = runTest(main) {
        val reversed = QueuedReviews.all.reversed()
        source.answer = { FakeReviewQueue.Answer.Queue(QueuedReviews.queue(reversed), NOW) }

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(2690, 2694, 2701), ids)
        assertEquals(ReviewQueueContent.ROWS, state.content)
        assertEquals(3, state.waiting)
        assertTrue(state.showsWaiting)
    }

    @Test
    fun `an empty queue shows the empty state in the list and the workspace, with no count`() = runTest(main) {
        source.answer = { FakeReviewQueue.Answer.Queue(QueuedReviews.queue(emptyList()), NOW) }

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(ReviewQueueContent.EMPTY, state.content)
        assertFalse(state.showsWaiting)
        assertEquals(DesignR.string.review_queue_empty, state.workspaceText)
    }

    @Test
    fun `loading shows until the first answer, with the workspace asking for a pick`() = runTest(main) {
        val gate = source.holdNext()

        viewModel.start()
        testScheduler.advanceUntilIdle()
        assertEquals(ReviewQueueContent.LOADING, state.content)
        assertEquals(DesignR.string.review_workspace_pick, state.workspaceText)

        gate.complete(FakeReviewQueue.Answer.Queue(QueuedReviews.queue(), NOW))
        testScheduler.advanceUntilIdle()
        assertEquals(ReviewQueueContent.ROWS, state.content)
    }

    @Test
    fun `offline reads the cached queue`() = runTest(main) {
        val fetchedAt = NOW.minus(Duration.ofHours(2))
        source.answer = { FakeReviewQueue.Answer.Fail(DecisionError.UNREACHABLE) }
        source.saved = CachedReviewQueue(QueuedReviews.queue(listOf(QueuedReviews.auditLog)), fetchedAt)

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(2690), ids)
        assertTrue(state.isOffline)
        assertEquals(fetchedAt, state.offlineSince)
    }

    @Test
    fun `offline with nothing saved says so`() = runTest(main) {
        source.answer = { FakeReviewQueue.Answer.Fail(DecisionError.UNREACHABLE) }

        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(ReviewQueueContent.NOTHING_SAVED, state.content)
    }

    @Test
    fun `a refresh error keeps the last list, marked offline since its fetch, and ends the refresh`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()
        source.answer = { FakeReviewQueue.Answer.Fail(DecisionError.REFUSED) }

        viewModel.refresh()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(2701, 2694, 2690), ids)
        assertTrue(state.lastLoadFailed)
        assertEquals(NOW, state.offlineSince)
        assertFalse(state.refreshing)
    }

    @Test
    fun `a pull to refresh shows its indicator until the answer`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()
        val gate = source.holdNext()

        viewModel.refresh()
        testScheduler.advanceUntilIdle()
        assertTrue(state.refreshing)
        assertEquals(2, source.loads)

        gate.complete(FakeReviewQueue.Answer.Queue(QueuedReviews.queue(listOf(QueuedReviews.seatCount)), NOW))
        testScheduler.advanceUntilIdle()
        assertFalse(state.refreshing)
        assertEquals(listOf(2701), ids)
    }

    @Test
    fun `a row carries the task, priority, agent, first failed note, counts, wait and verdicts`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        val row = state.rows.first().content
        assertEquals("W2701", row.identifier)
        assertEquals("Add seat count to org admin page", row.title)
        assertEquals(Priority.Critical, row.priority)
        assertEquals("Claude", row.agent?.name)
        assertEquals("The member query sits in the LiveView, not the Organizations context.", row.issue)
        assertEquals(3, row.holdsUp)
        assertEquals(4, row.files)
        assertNull(row.size)
        assertEquals(Duration.ofMinutes(2), row.waited)
        assertEquals(
            listOf(VerdictState.Passed, VerdictState.Passed, VerdictState.Failed, VerdictState.Passed),
            row.verdicts.map { verdict -> verdict.state }
        )
    }

    @Test
    fun `a large change offered without Approve is too large for a phone, and one with Approve is large`() =
        runTest(main) {
            val approvable = QueuedReviews.billingExport.copy(
                decision = QueuedReviews.seatCount.decision.copy(id = "review-1"),
                taskId = 1
            )
            source.answer = {
                FakeReviewQueue.Answer.Queue(QueuedReviews.queue(listOf(QueuedReviews.billingExport, approvable)), NOW)
            }

            viewModel.start()
            testScheduler.advanceUntilIdle()

            assertEquals(
                listOf(ReviewSizeLabel.TooLargeForPhone, ReviewSizeLabel.Large),
                state.rows.map {
                    it.content.size
                }
            )
        }

    @Test
    fun `a large change that offers neither action names no place to approve it`() {
        val review = QueuedReviews.billingExport.copy(
            decision = QueuedReviews.billingExport.decision.copy(actions = emptyList())
        )

        assertEquals(ReviewSizeLabel.LargeWithoutActions, ReviewQueueRow.of(review, NOW).content.size)
    }

    @Test
    fun `a review that has waited an hour or more draws its age as a long wait`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(
            listOf(WaitTone.Recent, WaitTone.Recent, WaitTone.Long),
            state.rows.map { row -> row.content.waitTone }
        )
    }

    @Test
    fun `a review one minute short of an hour is not yet a long wait`() {
        val review = QueuedReviews.auditLog.copy(
            decision = QueuedReviews.auditLog.decision.copy(since = NOW.minus(Duration.ofMinutes(59)))
        )

        assertEquals(WaitTone.Recent, ReviewQueueRow.of(review, NOW).content.waitTone)
    }

    @Test
    fun `a review with no time it waited since has no age and no long wait`() {
        val review = QueuedReviews.auditLog.copy(decision = QueuedReviews.auditLog.decision.copy(since = null))

        val content = ReviewQueueRow.of(review, NOW).content
        assertNull(content.waited)
        assertEquals(WaitTone.Recent, content.waitTone)
    }

    @Test
    fun `no file count when files_unknown is true`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(4, 14, null), state.rows.map { row -> row.content.files })
    }

    @Test
    fun `a me inbox update fetches again`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()
        source.answer = { FakeReviewQueue.Answer.Queue(QueuedReviews.queue(listOf(QueuedReviews.auditLog)), NOW) }

        source.changes.emit(Unit)
        testScheduler.advanceUntilIdle()

        assertEquals(2, source.loads)
        assertEquals(listOf(2690), ids)
    }

    @Test
    fun `a reconnect and a return online fetch again`() = runTest(main) {
        viewModel.start()
        testScheduler.advanceUntilIdle()

        source.reconnected.emit(Unit)
        testScheduler.advanceUntilIdle()
        source.network.value = false
        testScheduler.advanceUntilIdle()
        assertTrue(state.isOffline)
        source.network.value = true
        testScheduler.advanceUntilIdle()

        assertEquals(3, source.loads)
        assertFalse(state.isOffline)
    }

    @Test
    fun `a sign-out drops the answer on its way`() = runTest(main) {
        val gate = source.holdNext()
        viewModel.start()
        testScheduler.advanceUntilIdle()

        viewModel.forget()
        gate.complete(FakeReviewQueue.Answer.Queue(QueuedReviews.queue(), NOW))
        testScheduler.advanceUntilIdle()

        assertEquals(listOf(false), source.shown)
        assertEquals(ReviewQueueContent.LOADING, state.content)
    }

    @Test
    fun `a late answer does not overwrite the cache`() = runTest(main) {
        val cache = cache()
        val gate = CompletableDeferred<Unit>()
        val fixtures = FixtureStrideApi()
        val newer = FixtureStrideApi(mapOf(REVIEWS to oneReview()))
        var calls = 0
        val api = object : StrideApi by fixtures {
            override suspend fun listMyReviews(): ReviewQueueResponse {
                calls += 1
                if (calls > 1) return newer.listMyReviews()
                gate.await()
                return fixtures.listMyReviews()
            }
        }
        val queue = Recording(repository(api, cache))
        val viewModel = ReviewQueueViewModel(Lazy { queue }, FIXED_CLOCK)
        viewModel.start()
        runCurrent()

        live.push(LiveTopic.INBOX, LiveUpdate.Decisions(fixtures.listMyDecisions().data))
        assertEquals(DecisionLoad.Loaded, queue.done.receive())
        gate.complete(Unit)
        assertEquals(DecisionLoad.Loaded, queue.done.receive())

        assertEquals(listOf(4818), queue.cached()?.queue?.reviews?.map { review -> review.taskId })
        assertEquals(listOf(4818), viewModel.uiState.value.rows.map { row -> row.taskId })
    }

    /** A cache on a real database, on a thread of its own: Room refuses the main thread a Robolectric test runs on. */
    private fun cache(): Cache {
        val thread = Executors.newSingleThreadExecutor().also { executor = it }
        val dispatcher: ExecutorCoroutineDispatcher = thread.asCoroutineDispatcher()
        return Cache.create(context, dispatcher, FIXED_CLOCK)
    }

    private fun repository(api: StrideApi, cache: Cache): ReviewQueueRepository =
        ReviewQueueRepository.create(api, cache, live, Connectivity.create(context), SERVER, FIXED_CLOCK)

    private fun fixture(): JSONObject =
        JSONObject(requireNotNull(javaClass.getResource("/$REVIEWS.json")) { "no $REVIEWS fixture" }.readText())

    /** The fixture's second review alone. */
    private fun oneReview(): String {
        val item = fixture().getJSONArray("data").getJSONObject(1)
        return JSONObject().put("data", JSONArray().put(item)).toString()
    }

    /** The real repository, reporting each load's end and always online, so a test waits on the cache's thread. */
    private class Recording(private val inner: ReviewQueueSource) : ReviewQueueSource by inner {
        val done = Channel<DecisionLoad>(Channel.UNLIMITED)

        override suspend fun load(show: (ReviewQueue, Instant) -> Boolean): DecisionLoad =
            inner.load(show).also { result -> done.send(result) }

        override fun online(): Flow<Boolean> = flowOf(true)
    }

    /** A channel the test pushes to by hand. */
    private class FakeLiveUpdates : LiveUpdates {
        override val state: MutableStateFlow<LiveState> = MutableStateFlow(LiveState.IDLE)
        private val pushes = MutableSharedFlow<Pair<LiveTopic, LiveUpdate>>(replay = 8)

        override fun updates(topic: LiveTopic): Flow<LiveUpdate> =
            pushes.filter { (to, _) -> to == topic }.map { (_, update) -> update }

        fun push(topic: LiveTopic, update: LiveUpdate) {
            check(pushes.tryEmit(topic to update))
        }
    }

    private companion object {
        const val REVIEWS = "listMyReviews"
        const val SERVER = "https://www.stridelikeaboss.com"
    }
}
