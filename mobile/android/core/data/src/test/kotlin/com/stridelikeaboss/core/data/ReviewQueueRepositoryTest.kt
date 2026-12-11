package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import com.stridelikeaboss.core.network.generated.models.MeAgents
import com.stridelikeaboss.core.network.live.LiveState
import com.stridelikeaboss.core.network.live.LiveTopic
import com.stridelikeaboss.core.network.live.LiveUpdate
import com.stridelikeaboss.core.network.live.LiveUpdates
import com.stridelikeaboss.core.network.strideJson
import java.time.Clock
import java.time.Instant
import java.time.ZoneOffset
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Reading the review queue: the mapping, the cache it keeps to the queue, and the signals to fetch again. */
@RunWith(AndroidJUnit4::class)
class ReviewQueueRepositoryTest {
    @get:Rule
    internal val rule = CacheRule()

    private val channel = FakeLiveUpdates()

    @Test
    fun `a load keeps the server's order`() = runTest {
        val queue = loaded(repository())

        assertEquals(listOf(4812, 4818, 4821), queue.reviews.map { it.taskId })
        assertFalse(queue.full)
    }

    @Test
    fun `a review keeps its size and its decision`() = runTest {
        val review = loaded(repository()).reviews.first()

        assertEquals(ReviewChangeSize(files = 4, large = false), review.size)
        assertEquals("W101", review.decision.identifier)
        assertEquals(
            "One view model reads the store directly.",
            (review.decision.detail as DecisionDetail.Review).firstFailedNote
        )
    }

    @Test
    fun `a large change keeps its mark`() = runTest {
        assertEquals(ReviewChangeSize(files = 14, large = true), loaded(repository()).reviews[1].size)
    }

    @Test
    fun `files the server could not count read as no count`() = runTest {
        val body = fixture().replace("\"files_unknown\": false", "\"files_unknown\": true")

        val sizes = loaded(repository(FixtureStrideApi(mapOf(REVIEWS to body)))).reviews.map { it.size?.files }

        assertEquals(listOf(null, null, null), sizes)
    }

    @Test
    fun `a size that does not decode leaves the review with no size`() = runTest {
        val body = fixture().replaceFirst("\"large_change\": false", "\"large_change\": \"no\"")

        assertNull(loaded(repository(FixtureStrideApi(mapOf(REVIEWS to body)))).reviews.first().size)
    }

    @Test
    fun `a kind other than a review is left out`() = runTest {
        val body = fixture().replaceFirst("\"kind\": \"review\"", "\"kind\": \"released\"")

        assertEquals(
            listOf(4818, 4821),
            loaded(repository(FixtureStrideApi(mapOf(REVIEWS to body)))).reviews.map {
                it.taskId
            }
        )
    }

    @Test
    fun `an answer shown is cached with its fetch time`() = runTest {
        val repository = repository()

        repository.load { _, _ -> true }

        val kept = repository.cached()
        assertEquals(NOW, kept?.fetchedAt)
        assertEquals(listOf(4812, 4818, 4821), kept?.queue?.reviews?.map { it.taskId })
    }

    @Test
    fun `an answer shown removes the cached reviews it no longer lists`() = runTest {
        val cache = rule.cache()
        cache.store("gone", reviewText(9999), cache.epoch())
        cache.store("listed", reviewText(4812), cache.epoch())

        repository(cache = cache).load { _, _ -> true }

        assertNull(cache.cached(reviewText(9999)))
        assertEquals("listed", cache.cached(reviewText(4812))?.value)
    }

    @Test
    fun `a full queue removes nothing`() = runTest {
        val cache = rule.cache()
        cache.store("kept", reviewText(9999), cache.epoch())

        val queue = loaded(repository(FixtureStrideApi(mapOf(REVIEWS to fullQueue())), cache))

        assertTrue(queue.full)
        assertEquals("kept", cache.cached(reviewText(9999))?.value)
    }

    @Test
    fun `an answer the screen dropped is not cached and removes nothing`() = runTest {
        val cache = rule.cache()
        cache.store("kept", reviewText(9999), cache.epoch())
        val repository = repository(cache = cache)

        repository.load { _, _ -> false }

        assertNull(repository.cached())
        assertEquals("kept", cache.cached(reviewText(9999))?.value)
    }

    @Test
    fun `an answer the screen dropped still refuses a late store of a review it left out`() = runTest {
        val cache = rule.cache()
        val early = cache.epoch()

        repository(cache = cache).load { _, _ -> false }

        failure<CacheException.Superseded> { cache.store("late", reviewText(9999), early) }
    }

    @Test
    fun `a full answer the screen dropped refuses no store`() = runTest {
        val cache = rule.cache()
        val early = cache.epoch()

        repository(FixtureStrideApi(mapOf(REVIEWS to fullQueue())), cache).load { _, _ -> false }

        succeeds { cache.store("late", reviewText(9999), early) }
    }

    @Test
    fun `an answer that set out before a wipe is shown and not cached`() = runTest {
        val cache = rule.cache()
        val repository = repository(FixtureStrideApi(onCall = { cache.wipeBlocking() }), cache)

        assertEquals(DecisionLoad.Loaded, repository.load { _, _ -> true })
        assertNull(repository.cached())
    }

    @Test
    fun `no network is unreachable`() = runTest {
        val load = repository(FixtureStrideApi(unreachable = setOf(REVIEWS))).load { _, _ -> true }

        assertEquals(DecisionLoad.Failed(DecisionError.UNREACHABLE), load)
    }

    @Test
    fun `a body the app cannot read is refused and shows nothing`() = runTest {
        var shown = false

        val load = repository(FixtureStrideApi(mapOf(REVIEWS to "{\"data\": {}}"))).load { _, _ ->
            shown = true
            true
        }

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load)
        assertFalse(shown)
    }

    @Test
    fun `an empty cache has nothing to show`() = runTest {
        assertNull(repository().cached())
    }

    @Test
    fun `each push of the inbox is a signal to fetch again`() = runTest {
        channel.push(LiveTopic.INBOX, LiveUpdate.Agents(MeAgents(agents = emptyList(), goals = emptyList())))
        channel.push(LiveTopic.INBOX, LiveUpdate.Decisions(decisions()))
        channel.push(LiveTopic.INBOX, LiveUpdate.Decisions(decisions()))

        val seen = listen(repository().inboxChanges())

        assertEquals(2, seen.size)
    }

    @Test
    fun `connecting again after a drop is a reconnect`() = runTest {
        val seen = listen(repository().reconnects())
        channel.state.value = LiveState.LIVE
        runCurrent()

        channel.state.value = LiveState.WAITING
        runCurrent()
        channel.state.value = LiveState.LIVE
        runCurrent()

        assertEquals(1, seen.size)
    }

    @Test
    fun `the network state comes from the device`() = runTest {
        val network = MutableStateFlow(false)
        val seen = listen(repository(network = network).online())

        network.value = true
        runCurrent()

        assertEquals(listOf(false, true), seen)
    }

    private suspend fun loaded(repository: ReviewQueueRepository): ReviewQueue {
        var shown: ReviewQueue? = null
        val load = repository.load { queue, _ ->
            shown = queue
            true
        }
        assertEquals(DecisionLoad.Loaded, load)
        return requireNotNull(shown)
    }

    private fun repository(
        api: FixtureStrideApi = FixtureStrideApi(),
        cache: Cache = rule.cache(),
        network: Flow<Boolean> = emptyFlow()
    ): ReviewQueueRepository = ReviewQueueRepository(
        api = api,
        cache = cache,
        channel = channel,
        network = network,
        server = SERVER,
        clock = Clock.fixed(NOW, ZoneOffset.UTC)
    )

    private fun <T> TestScope.listen(flow: Flow<T>): List<T> {
        val seen = mutableListOf<T>()
        backgroundScope.launch { flow.collect { seen += it } }
        runCurrent()
        return seen
    }

    private fun fixture(): String = resource(REVIEWS)

    private fun resource(name: String): String =
        requireNotNull(javaClass.getResource("/$name.json")) { "no $name fixture" }.readText()

    /** The fixture's first review a hundred times over, each under its own task id. */
    private fun fullQueue(): String {
        val item = JSONObject(fixture()).getJSONArray("data").getJSONObject(0)
        val rows = JSONArray()
        repeat(REVIEW_QUEUE_CAP) { index ->
            rows.put(JSONObject(item.toString()).put("id", "review-${index + 1}").put("task_id", index + 1))
        }
        return JSONObject().put("data", rows).toString()
    }

    private fun decisions() =
        strideJson.decodeFromString(DecisionListResponse.serializer(), resource("listMyDecisions")).data

    /** Wipes from inside the fake's call, which is not suspending, as a sign-out between the epoch and the store. */
    private fun Cache.wipeBlocking() {
        kotlinx.coroutines.runBlocking { wipe() } // lesson-ok: a test fake's synchronous hook
    }

    /** A channel the test pushes to by hand. */
    private class FakeLiveUpdates : LiveUpdates {
        override val state: MutableStateFlow<LiveState> = MutableStateFlow(LiveState.IDLE)
        private val pushes = MutableSharedFlow<Pair<LiveTopic, LiveUpdate>>(replay = 8)

        override fun updates(topic: LiveTopic): Flow<LiveUpdate> = flow {
            pushes.collect { (to, update) -> if (to == topic) emit(update) }
        }

        fun push(topic: LiveTopic, update: LiveUpdate) {
            check(pushes.tryEmit(topic to update))
        }
    }

    private companion object {
        const val REVIEWS = "listMyReviews"
        const val SERVER = "https://www.stridelikeaboss.com"
        val NOW: Instant = CacheRule.NOW
    }
}
