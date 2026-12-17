package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.time.Clock
import java.time.Instant
import java.time.LocalDate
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

/** Reading the targets: the mapping and the cache. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class TargetRepositoryTest {
    @get:Rule
    internal val rule = CacheRule()

    @Test
    fun `a load maps the targets in the server's order`() = runTest {
        val targets = loaded(repository())

        assertEquals(
            listOf(
                Target(
                    id = 3,
                    name = "1.0 launch",
                    status = "at_risk",
                    due = LocalDate.of(2026, 12, 15),
                    estimate = LocalDate.of(2026, 12, 19),
                    goalCount = 5,
                    completed = 6,
                    total = 20,
                    owner = true,
                    canOpen = true,
                    archived = false
                ),
                Target(
                    id = 7,
                    name = "SOC 2 evidence",
                    status = "on_track",
                    due = LocalDate.of(2027, 1, 31),
                    estimate = null,
                    goalCount = 3,
                    completed = 6,
                    total = 18,
                    owner = false,
                    canOpen = true,
                    archived = false
                )
            ),
            targets
        )
    }

    @Test
    fun `an archived target says so`() = runTest {
        val body = fixture().replaceFirst("\"archived_at\": null", "\"archived_at\": \"2026-12-01T09:00:00Z\"")

        val targets = loaded(repository(FixtureStrideApi(mapOf(TARGETS to body))))

        assertEquals(listOf(true, false), targets.map { it.archived })
    }

    @Test
    fun `a server that does not say can_open leaves it unknown`() = runTest {
        val body = fixture().replace("\"can_open\": true,", "")

        val targets = loaded(repository(FixtureStrideApi(mapOf(TARGETS to body))))

        assertEquals(listOf<Boolean?>(null, null), targets.map { it.canOpen })
    }

    @Test
    fun `a status the app does not know keeps the server's unknown value`() = runTest {
        val body = fixture().replace("\"status\": \"on_track\"", "\"status\": \"paused\"")

        val targets = loaded(repository(FixtureStrideApi(mapOf(TARGETS to body))))

        assertEquals("unknown_default_open_api", targets[1].status)
    }

    @Test
    fun `counts below 0 read as 0`() = runTest {
        val body = fixture()
            .replace("\"goal_count\": 5", "\"goal_count\": -5")
            .replace("\"completed\": 6,\n        \"total\": 20", "\"completed\": -6,\n        \"total\": -20")

        val target = loaded(repository(FixtureStrideApi(mapOf(TARGETS to body)))).first()

        assertEquals(listOf(0, 0, 0), listOf(target.goalCount, target.completed, target.total))
    }

    @Test
    fun `an answer shown is cached with its fetch time`() = runTest {
        val repository = repository()
        var shownAt: Instant? = null

        repository.load { _, at ->
            shownAt = at
            true
        }

        val kept = succeeds { repository.cached() }
        assertEquals(NOW, shownAt)
        assertEquals(NOW, kept?.fetchedAt)
        assertEquals(listOf("1.0 launch", "SOC 2 evidence"), kept?.targets?.map { it.name })
    }

    @Test
    fun `an answer the screen dropped is not cached`() = runTest {
        val repository = repository()

        repository.load { _, _ -> false }

        assertNull(succeeds { repository.cached() })
    }

    @Test
    fun `an answer that set out before a wipe is shown and not cached`() = runTest {
        val cache = rule.cache()
        val repository = repository(FixtureStrideApi(onCall = { cache.wipeBlocking() }), cache)

        val load = repository.load { _, _ -> true }

        assertEquals(DecisionLoad.Loaded, load)
        assertNull(succeeds { repository.cached() })
    }

    @Test
    fun `no network is unreachable`() = runTest {
        val load = repository(FixtureStrideApi(unreachable = setOf(TARGETS))).load { _, _ -> true }

        assertEquals(DecisionLoad.Failed(DecisionError.UNREACHABLE), load)
    }

    @Test
    fun `a body the app cannot read is refused and shows nothing`() = runTest {
        var shown = false

        val load = repository(FixtureStrideApi(mapOf(TARGETS to "{\"data\": {}}"))).load { _, _ ->
            shown = true
            true
        }

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load)
        assertEquals(false, shown)
    }

    @Test
    fun `an empty cache has nothing to show`() = runTest {
        assertNull(succeeds { repository().cached() })
    }

    @Test
    fun `a cache that cannot open has nothing to show`() = runTest {
        val cache = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        assertNull(succeeds { repository(cache = cache).cached() })
    }

    @Test
    fun `the network state comes from the device`() = runTest {
        val network = MutableStateFlow(false)
        val seen = listen(repository(network = network).online())

        network.value = true
        runCurrent()

        assertEquals(listOf(false, true), seen)
    }

    private suspend fun loaded(repository: TargetRepository): List<Target> {
        var shown: List<Target>? = null
        val load = repository.load { targets, _ ->
            shown = targets
            true
        }
        assertEquals(DecisionLoad.Loaded, load)
        return requireNotNull(shown)
    }

    private fun repository(
        api: FixtureStrideApi = FixtureStrideApi(),
        cache: Cache = rule.cache(),
        network: Flow<Boolean> = emptyFlow()
    ): TargetRepository =
        TargetRepository(api = api, cache = cache, network = network, clock = Clock.fixed(NOW, ZoneOffset.UTC))

    private fun <T> TestScope.listen(flow: Flow<T>): List<T> {
        val seen = mutableListOf<T>()
        backgroundScope.launch { flow.collect { seen += it } }
        runCurrent()
        return seen
    }

    private fun fixture(): String = requireNotNull(javaClass.getResource("/$TARGETS.json")) {
        "no $TARGETS fixture"
    }.readText()

    /** Wipes from inside the fake's call, which is not suspending, as a sign-out between the epoch and the store. */
    private fun Cache.wipeBlocking() {
        kotlinx.coroutines.runBlocking { wipe() } // lesson-ok: a test fake's synchronous hook
    }

    private companion object {
        const val TARGETS = "listMyTargets"
        val NOW: Instant = CacheRule.NOW
    }
}
