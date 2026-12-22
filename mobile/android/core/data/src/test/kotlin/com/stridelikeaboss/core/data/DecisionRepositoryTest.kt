package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.cash.turbine.test
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.models.DecisionList
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import com.stridelikeaboss.core.network.generated.models.MeAgents
import com.stridelikeaboss.core.network.live.LiveState
import com.stridelikeaboss.core.network.live.LiveTopic
import com.stridelikeaboss.core.network.live.LiveUpdate
import com.stridelikeaboss.core.network.live.LiveUpdates
import com.stridelikeaboss.core.network.strideJson
import java.time.Clock
import java.time.Duration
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
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Reading the decisions: the mapping, the cache, the live pushes and the reconnects. */
@RunWith(AndroidJUnit4::class)
class DecisionRepositoryTest {
    @get:Rule
    internal val rule = CacheRule()

    private val channel = FakeLiveUpdates()

    private var stored = 0

    @Test
    fun `a load maps the fixture in the server's order`() = runTest {
        val inbox = loaded(repository())

        assertEquals(
            listOf("review-4812", "released-9001", "claim_expired-4814", "hook_failed-4815", "ready_empty-12"),
            inbox.items.map { it.id }
        )
        assertEquals(DecisionCounts(waiting = 4, heldUp = 3, agentsWorking = 1), inbox.counts)
    }

    @Test
    fun `a review keeps its summary verdicts and actions`() = runTest {
        val review = loaded(repository()).items.first()

        assertEquals(Instant.parse("2026-11-18T09:30:00Z"), review.since)
        assertEquals(4812, review.taskId)
        assertEquals("Stride Development", review.boardName)
        assertEquals("W101", review.identifier)
        assertEquals("Add a sign-in screen", review.title)
        assertEquals("high", review.priority)
        assertEquals("Claude", review.agent)
        assertEquals(2, review.holdsUp)
        assertEquals(
            listOf(
                DecisionAction.OPEN_REVIEW,
                DecisionAction.APPROVE,
                DecisionAction.REQUEST_CHANGES,
                DecisionAction.OPEN_ON_WEB
            ),
            review.actions
        )
        assertEquals("https://www.stridelikeaboss.com/boards/12/tasks/4812", review.webUrl)
        assertEquals(
            DecisionDetail.Review(
                verdicts = listOf(
                    DecisionVerdict(DecisionSection.ACCEPTANCE_CRITERIA, passed = true),
                    DecisionVerdict(DecisionSection.TESTING_STRATEGY, passed = true),
                    DecisionVerdict(DecisionSection.PATTERNS, passed = false),
                    DecisionVerdict(DecisionSection.SECURITY_CONSIDERATIONS, passed = null)
                ),
                firstFailedNote = "One view model reads the store directly."
            ),
            review.detail
        )
    }

    @Test
    fun `each other kind keeps its details`() = runTest {
        val details = loaded(repository()).items.drop(1).map { it.detail }

        assertEquals(
            listOf(
                DecisionDetail.Released("Needs a design decision on cache size"),
                DecisionDetail.ClaimExpired(
                    Instant.parse("2026-11-19T15:00:00Z"),
                    Instant.parse("2026-11-19T16:00:00Z")
                ),
                DecisionDetail.HookFailed(exitCode = 1, duration = Duration.ofMillis(48_210)),
                DecisionDetail.ReadyEmpty(idleAgents = 2, backlogCount = 5)
            ),
            details
        )
    }

    @Test
    fun `a kind the app does not know is left out`() = runTest {
        val body = fixture().replace("\"kind\": \"released\"", "\"kind\": \"poll\"")

        val ids = loaded(repository(FixtureStrideApi(mapOf(DECISIONS to body)))).items.map { it.id }

        assertEquals(listOf("review-4812", "claim_expired-4814", "hook_failed-4815", "ready_empty-12"), ids)
    }

    @Test
    fun `an action or a section the app does not know is left out`() = runTest {
        val body = fixture()
            .replace("\"approve\",", "\"snooze\",")
            .replace("\"section\": \"patterns\"", "\"section\": \"style\"")

        val review = loaded(repository(FixtureStrideApi(mapOf(DECISIONS to body)))).items.first()

        assertEquals(
            listOf(DecisionAction.OPEN_REVIEW, DecisionAction.REQUEST_CHANGES, DecisionAction.OPEN_ON_WEB),
            review.actions
        )
        assertEquals(
            listOf(
                DecisionSection.ACCEPTANCE_CRITERIA,
                DecisionSection.TESTING_STRATEGY,
                DecisionSection.SECURITY_CONSIDERATIONS
            ),
            (review.detail as DecisionDetail.Review).verdicts.map { it.section }
        )
    }

    @Test
    fun `details that do not decode keep the card with empty fields`() = runTest {
        val body = fixture()
            .replace("\"duration_ms\": 48210", "\"duration_ms\": \"long\"")
            .replace("\"idle_agents\": 2", "\"idle_agents\": \"two\"")

        val items = loaded(repository(FixtureStrideApi(mapOf(DECISIONS to body)))).items

        assertEquals(DecisionDetail.HookFailed(exitCode = null, duration = null), items[3].detail)
        assertEquals(DecisionDetail.ReadyEmpty(idleAgents = 0, backlogCount = 0), items[4].detail)
    }

    @Test
    fun `counts below 0 read as 0`() = runTest {
        val body = fixture()
            .replace("\"waiting\": 4", "\"waiting\": -1")
            .replace("\"held_up\": 3", "\"held_up\": -2")
            .replace("\"agents_working\": 1", "\"agents_working\": -3")
            .replace("\"backlog_count\": 5", "\"backlog_count\": -5")

        val inbox = loaded(repository(FixtureStrideApi(mapOf(DECISIONS to body))))

        assertEquals(DecisionCounts(waiting = 0, heldUp = 0, agentsWorking = 0), inbox.counts)
        assertEquals(DecisionDetail.ReadyEmpty(idleAgents = 2, backlogCount = 0), inbox.items[4].detail)
    }

    @Test
    fun `a link to the server's own pages is kept`() {
        assertTrue(isPageOf("https://www.stridelikeaboss.com/boards/12", SERVER))
        assertTrue(isPageOf("HTTPS://WWW.STRIDELIKEABOSS.COM/boards/12", SERVER))
    }

    @Test
    fun `a link to another host is dropped`() = runTest {
        val body = fixture().replace(
            "https://www.stridelikeaboss.com/boards/12/tasks/4812",
            "https://stridelikeaboss.com.example.net/boards/12/tasks/4812"
        )

        val review = loaded(repository(FixtureStrideApi(mapOf(DECISIONS to body)))).items.first()

        assertNull(review.webUrl)
    }

    @Test
    fun `a link with another scheme is refused`() {
        assertEquals(false, isPageOf("http://www.stridelikeaboss.com/boards/12", SERVER))
    }

    @Test
    fun `a link with another port is refused`() {
        assertEquals(false, isPageOf("https://www.stridelikeaboss.com:8443/boards/12", SERVER))
    }

    @Test
    fun `a link with a user part is refused`() {
        assertEquals(false, isPageOf("https://evil@www.stridelikeaboss.com/boards/12", SERVER))
    }

    @Test
    fun `a link with no host is refused`() {
        assertEquals(false, isPageOf("javascript:alert(1)", SERVER))
    }

    @Test
    fun `a link that is not a URI is refused`() {
        assertEquals(false, isPageOf("https://www.stride likeaboss.com/", SERVER))
    }

    @Test
    fun `an answer shown is cached with its fetch time`() = runTest {
        val repository = repository()

        repository.load { _, _ -> true }

        val kept = repository.cached()
        assertEquals(NOW, kept?.fetchedAt)
        assertEquals(5, kept?.inbox?.items?.size)
    }

    @Test
    fun `the fetch time handed to the screen is the clock's`() = runTest {
        var shownAt: Instant? = null

        repository().load { _, at ->
            shownAt = at
            true
        }

        assertEquals(NOW, shownAt)
    }

    @Test
    fun `an answer the screen dropped is not cached`() = runTest {
        val repository = repository()

        repository.load { _, _ -> false }

        assertNull(repository.cached())
    }

    @Test
    fun `an answer that set out before a wipe is shown and not cached`() = runTest {
        val cache = rule.cache()
        val repository = repository(FixtureStrideApi(onCall = { cache.wipeBlocking() }), cache)

        val load = repository.load { _, _ -> true }

        assertEquals(DecisionLoad.Loaded, load)
        assertNull(repository.cached())
    }

    @Test
    fun `no network is unreachable`() = runTest {
        val load = repository(FixtureStrideApi(unreachable = setOf(DECISIONS))).load { _, _ -> true }

        assertEquals(DecisionLoad.Failed(DecisionError.UNREACHABLE), load)
    }

    @Test
    fun `a body the app cannot read is refused and shows nothing`() = runTest {
        var shown = false

        val load = repository(FixtureStrideApi(mapOf(DECISIONS to "{\"data\": {}}"))).load { _, _ ->
            shown = true
            true
        }

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load)
        assertEquals(false, shown)
    }

    @Test
    fun `a claim date with no offset keeps the card with no times`() = runTest {
        val body = fixture().replace(
            "\"claimed_at\": \"2026-11-19T15:00:00Z\"",
            "\"claimed_at\": \"2026-11-19T15:00:00\""
        )

        val items = loaded(repository(FixtureStrideApi(mapOf(DECISIONS to body)))).items

        assertEquals(DecisionDetail.ClaimExpired(claimedAt = null, expiredAt = null), items[2].detail)
    }

    @Test
    fun `an empty cache has nothing to show`() = runTest {
        assertNull(repository().cached())
    }

    @Test
    fun `a cache that cannot open has nothing to show`() = runTest {
        val cache = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        assertNull(succeeds { repository(cache = cache).cached() })
    }

    @Test
    fun `each push of the inbox is shown and cached`() = runTest {
        val repository = repository()
        channel.push(LiveTopic.INBOX, LiveUpdate.Decisions(list(fixture().replace("\"waiting\": 4", "\"waiting\": 9"))))

        repository.live().test {
            assertEquals(9, awaitItem().counts.waiting)
        }

        assertEquals(9, succeeds { repository.cached() }?.inbox?.counts?.waiting)
    }

    @Test
    fun `a load that is stored tells the listener once`() = runTest {
        repository().load { _, _ -> true }

        assertEquals(1, stored)
    }

    @Test
    fun `the listener finds the new list in the cache`() = runTest {
        val cache = rule.cache()
        var held: Int? = null
        val repository = DecisionRepository(
            api = FixtureStrideApi(),
            cache = cache,
            channel = channel,
            network = emptyFlow(),
            server = SERVER,
            clock = Clock.fixed(NOW, ZoneOffset.UTC),
            // lesson-ok: the listener is synchronous, as the widget's refresher is
            onStored = { held = kotlinx.coroutines.runBlocking { cache.waitingDecisions() }?.waiting }
        )

        repository.load { _, _ -> true }

        assertEquals(4, held)
    }

    @Test
    fun `a live push that is stored tells the listener`() = runTest {
        channel.push(LiveTopic.INBOX, LiveUpdate.Decisions(list(fixture())))

        repository().live().test { awaitItem() }

        assertEquals(1, stored)
    }

    @Test
    fun `an answer the screen dropped tells the listener nothing`() = runTest {
        repository().load { _, _ -> false }

        assertEquals(0, stored)
    }

    @Test
    fun `an answer a wipe overtook tells the listener nothing`() = runTest {
        val cache = rule.cache()

        repository(FixtureStrideApi(onCall = { cache.wipeBlocking() }), cache).load { _, _ -> true }

        assertEquals(0, stored)
    }

    @Test
    fun `a cache that cannot open tells the listener nothing`() = runTest {
        val cache = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        succeeds { repository(cache = cache).load { _, _ -> true } }

        assertEquals(0, stored)
    }

    @Test
    fun `a push of the agents is not a decision`() = runTest {
        channel.push(LiveTopic.INBOX, LiveUpdate.Agents(MeAgents(agents = emptyList(), goals = emptyList())))
        channel.push(LiveTopic.INBOX, LiveUpdate.Decisions(list(fixture().replace("\"waiting\": 4", "\"waiting\": 7"))))

        repository().live().test {
            assertEquals(7, awaitItem().counts.waiting)
        }
    }

    @Test
    fun `the first connect is not a reconnect`() = runTest {
        val seen = listen(repository().reconnects())

        channel.state.value = LiveState.CONNECTING
        runCurrent()
        channel.state.value = LiveState.LIVE
        runCurrent()

        assertEquals(0, seen.size)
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

    private suspend fun loaded(repository: DecisionRepository): DecisionInbox {
        var shown: DecisionInbox? = null
        val load = repository.load { inbox, _ ->
            shown = inbox
            true
        }
        assertEquals(DecisionLoad.Loaded, load)
        return requireNotNull(shown)
    }

    private fun repository(
        api: FixtureStrideApi = FixtureStrideApi(),
        cache: Cache = rule.cache(),
        network: Flow<Boolean> = emptyFlow()
    ): DecisionRepository = DecisionRepository(
        api = api,
        cache = cache,
        channel = channel,
        network = network,
        server = SERVER,
        clock = Clock.fixed(NOW, ZoneOffset.UTC),
        onStored = { stored += 1 }
    )

    private fun <T> TestScope.listen(flow: Flow<T>): List<T> {
        val seen = mutableListOf<T>()
        backgroundScope.launch { flow.collect { seen += it } }
        runCurrent()
        return seen
    }

    private fun fixture(): String =
        requireNotNull(javaClass.getResource("/$DECISIONS.json")) { "no $DECISIONS fixture" }.readText()

    private fun list(body: String): DecisionList =
        strideJson.decodeFromString(DecisionListResponse.serializer(), body).data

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
        const val DECISIONS = "listMyDecisions"
        const val SERVER = "https://www.stridelikeaboss.com"
        val NOW: Instant = CacheRule.NOW
    }
}
