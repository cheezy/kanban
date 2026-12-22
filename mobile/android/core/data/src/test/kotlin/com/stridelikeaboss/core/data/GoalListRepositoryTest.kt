package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.time.Clock
import java.time.Instant
import java.time.ZoneOffset
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Reading a filter's goals: the mapping and the cache. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class GoalListRepositoryTest {
    @get:Rule
    internal val rule = CacheRule()

    @Test
    fun `a load maps the page's goals and counts`() = runTest {
        val expected = GoalPage(
            goals = listOf(
                ListedGoal(
                    id = 4790,
                    identifier = "G88",
                    title = "Ship the Stride app",
                    board = "Mobile",
                    target = "1.0 launch",
                    completed = false,
                    counts = AgentGoalCounts(total = 9, completed = 4, doing = 2, review = 1, blocked = 0),
                    waitingOnYou = 1,
                    hookFailed = false
                )
            ),
            counts = GoalFilterCounts(open = 14, done = 31, noTarget = 5),
            total = 14,
            nextPage = null
        )

        assertEquals(expected, loaded(repository()))
    }

    @Test
    fun `a goal outside targets has no target`() = runTest {
        val body = fixture().replace(Regex("\"target\": \\{[^}]*\\}"), "\"target\": null")

        assertNull(loaded(repository(answering(body))).goals.single().target)
    }

    @Test
    fun `a completed goal says so`() = runTest {
        val body = fixture().replace("\"status\": \"in_progress\"", "\"status\": \"completed\"")

        assertEquals(true, loaded(repository(answering(body))).goals.single().completed)
    }

    @Test
    fun `a failed hook is kept`() = runTest {
        val body = fixture().replace("\"hook_failed\": false", "\"hook_failed\": true")

        assertEquals(true, loaded(repository(answering(body))).goals.single().hookFailed)
    }

    @Test
    fun `the next page is kept`() = runTest {
        val body = fixture().replace("\"next_page\": null", "\"next_page\": 2")

        assertEquals(2, loaded(repository(answering(body))).nextPage)
    }

    @Test
    fun `counts below 0 read as 0`() = runTest {
        val body = fixture()
            .replace("\"total\": 9", "\"total\": -9")
            .replace("\"completed\": 4", "\"completed\": -4")
            .replace("\"doing\": 2", "\"doing\": -2")
            .replace("\"review\": 1", "\"review\": -1")
            .replace("\"blocked\": 0", "\"blocked\": -3")
            .replace("\"waiting_on_you\": 1", "\"waiting_on_you\": -1")

        val goal = loaded(repository(answering(body))).goals.single()

        assertEquals(AgentGoalCounts(total = 0, completed = 0, doing = 0, review = 0, blocked = 0), goal.counts)
        assertEquals(0, goal.waitingOnYou)
    }

    @Test
    fun `filter counts below 0 read as 0`() = runTest {
        val body = fixture()
            .replace("\"open\": 14", "\"open\": -14")
            .replace("\"done\": 31", "\"done\": -31")
            .replace("\"no_target\": 5", "\"no_target\": -5")

        assertEquals(GoalFilterCounts(open = 0, done = 0, noTarget = 0), loaded(repository(answering(body))).counts)
    }

    @Test
    fun `a first page shown is cached with its fetch time`() = runTest {
        val repository = repository()
        var shownAt: Instant? = null

        repository.load(GoalsFilter.OPEN, 1) { _, at ->
            shownAt = at
            true
        }

        val kept = succeeds { repository.cached(GoalsFilter.OPEN) }
        assertEquals(NOW, shownAt)
        assertEquals(NOW, kept?.fetchedAt)
        assertEquals(listOf("G88"), kept?.page?.goals?.map { goal -> goal.identifier })
    }

    @Test
    fun `each filter keeps its own first page`() = runTest {
        val cache = rule.cache()
        val done = fixture().replace("\"identifier\": \"G88\"", "\"identifier\": \"G12\"")
        repository(cache = cache).load(GoalsFilter.OPEN, 1) { _, _ -> true }
        repository(answering(done), cache).load(GoalsFilter.DONE, 1) { _, _ -> true }

        val kept = GoalsFilter.entries.map { filter ->
            succeeds { repository(cache = cache).cached(filter) }?.page?.goals?.single()?.identifier
        }

        assertEquals(listOf("G88", "G12", null), kept)
    }

    @Test
    fun `the goals outside targets are cached under their own filter`() = runTest {
        val repository = repository()

        repository.load(GoalsFilter.NO_TARGET, 1) { _, _ -> true }

        assertEquals(1, succeeds { repository.cached(GoalsFilter.NO_TARGET) }?.page?.goals?.size)
        assertNull(succeeds { repository.cached(GoalsFilter.OPEN) })
    }

    @Test
    fun `a later page is shown and not cached`() = runTest {
        val repository = repository()
        var shown = 0

        repository.load(GoalsFilter.OPEN, 2) { _, _ ->
            shown += 1
            true
        }

        assertEquals(1, shown)
        assertNull(succeeds { repository.cached(GoalsFilter.OPEN) })
    }

    @Test
    fun `an answer the screen dropped is not cached`() = runTest {
        val repository = repository()

        repository.load(GoalsFilter.OPEN, 1) { _, _ -> false }

        assertNull(succeeds { repository.cached(GoalsFilter.OPEN) })
    }

    @Test
    fun `an answer that set out before a wipe is shown and not cached`() = runTest {
        val cache = rule.cache()
        val repository = repository(FixtureStrideApi(onCall = { cache.wipeBlocking() }), cache)

        val load = repository.load(GoalsFilter.OPEN, 1) { _, _ -> true }

        assertEquals(DecisionLoad.Loaded, load)
        assertNull(succeeds { repository.cached(GoalsFilter.OPEN) })
    }

    @Test
    fun `no network is unreachable`() = runTest {
        val repository = repository(FixtureStrideApi(unreachable = setOf(GOALS)))

        val load = repository.load(GoalsFilter.OPEN, 1) { _, _ -> true }

        assertEquals(DecisionLoad.Failed(DecisionError.UNREACHABLE), load)
    }

    @Test
    fun `a body the app cannot read is refused and shows nothing`() = runTest {
        var shown = false

        val load = repository(answering("{\"data\": {}}")).load(GoalsFilter.OPEN, 1) { _, _ ->
            shown = true
            true
        }

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load)
        assertEquals(false, shown)
    }

    @Test
    fun `an empty cache has nothing to show`() = runTest {
        assertNull(succeeds { repository().cached(GoalsFilter.OPEN) })
    }

    @Test
    fun `a cache that cannot open has nothing to show`() = runTest {
        val cache = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        assertNull(succeeds { repository(cache = cache).cached(GoalsFilter.OPEN) })
    }

    @Test
    fun `an answer still shows when the cache cannot open`() = runTest {
        val cache = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        assertEquals("G88", succeeds { loaded(repository(cache = cache)) }.goals.single().identifier)
    }

    @Test
    fun `the network state comes from the device`() = runTest {
        val network = MutableStateFlow(false)
        val seen = listen(repository(network = network).online())

        network.value = true
        runCurrent()

        assertEquals(listOf(false, true), seen)
    }

    private suspend fun loaded(repository: GoalListRepository): GoalPage {
        var shown: GoalPage? = null
        val load = repository.load(GoalsFilter.OPEN, 1) { page, _ ->
            shown = page
            true
        }
        assertEquals(DecisionLoad.Loaded, load)
        return requireNotNull(shown)
    }

    private fun answering(body: String) = FixtureStrideApi(mapOf(GOALS to body))

    private fun repository(
        api: FixtureStrideApi = FixtureStrideApi(),
        cache: Cache = rule.cache(),
        network: Flow<Boolean> = emptyFlow()
    ): GoalListRepository =
        GoalListRepository(api = api, cache = cache, network = network, clock = Clock.fixed(NOW, ZoneOffset.UTC))

    private fun <T> TestScope.listen(flow: Flow<T>): List<T> {
        val seen = mutableListOf<T>()
        backgroundScope.launch { flow.collect { seen += it } }
        runCurrent()
        return seen
    }

    private fun fixture(): String = requireNotNull(javaClass.getResource("/$GOALS.json")) {
        "no $GOALS fixture"
    }.readText()

    /** Wipes from inside the fake's call, which is not suspending, as a sign-out between the epoch and the store. */
    private fun Cache.wipeBlocking() {
        kotlinx.coroutines.runBlocking { wipe() } // lesson-ok: a test fake's synchronous hook
    }

    private companion object {
        const val GOALS = "listMyGoals"
        val NOW: Instant = CacheRule.NOW
    }
}
