package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.cash.turbine.test
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.models.DecisionList
import com.stridelikeaboss.core.network.generated.models.DecisionListResponse
import com.stridelikeaboss.core.network.generated.models.MeAgents
import com.stridelikeaboss.core.network.generated.models.MeAgentsResponse
import com.stridelikeaboss.core.network.live.LiveState
import com.stridelikeaboss.core.network.live.LiveTopic
import com.stridelikeaboss.core.network.live.LiveUpdate
import com.stridelikeaboss.core.network.live.LiveUpdates
import com.stridelikeaboss.core.network.strideJson
import java.time.Clock
import java.time.Instant
import java.time.ZoneOffset
import kotlinx.coroutines.ExperimentalCoroutinesApi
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
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Reading the agents: the mapping, the cache, the live pushes and the reconnects. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class AgentRepositoryTest {
    @get:Rule
    internal val rule = CacheRule()

    private val channel = FakeLiveUpdates()

    @Test
    fun `a load maps the agents in the server's order`() = runTest {
        val agents = loaded(repository()).agents

        assertEquals(
            listOf(
                Agent(
                    name = "Claude Opus 4.6",
                    ownerId = 12,
                    status = AgentStatus.WORKING,
                    stuck = false,
                    dormant = false,
                    lastActiveAt = Instant.parse("2026-11-20T09:14:02Z"),
                    currentTask = AgentTask("W2711", "Add the member table")
                ),
                Agent(
                    name = "Codex",
                    ownerId = null,
                    status = AgentStatus.IDLE,
                    stuck = false,
                    dormant = false,
                    lastActiveAt = Instant.parse("2026-11-20T07:02:40Z"),
                    currentTask = null
                )
            ),
            agents
        )
    }

    @Test
    fun `a load maps the goals with their counts`() = runTest {
        val goals = loaded(repository()).goals

        assertEquals(
            listOf(
                AgentGoal(
                    id = 4790,
                    identifier = "G88",
                    title = "Organization members",
                    counts = AgentGoalCounts(total = 9, completed = 4, doing = 1, review = 1, blocked = 0),
                    hookFailed = false
                )
            ),
            goals
        )
    }

    @Test
    fun `an agent waiting on a review reads as waiting`() = runTest {
        val body = fixture().replace("\"status\": \"working\"", "\"status\": \"waiting\"")

        val agents = loaded(repository(FixtureStrideApi(mapOf(AGENTS to body)))).agents

        assertEquals(AgentStatus.WAITING, agents.first().status)
    }

    @Test
    fun `a status the app does not know reads as idle`() = runTest {
        val body = fixture().replace("\"status\": \"working\"", "\"status\": \"napping\"")

        val agents = loaded(repository(FixtureStrideApi(mapOf(AGENTS to body)))).agents

        assertEquals(AgentStatus.IDLE, agents.first().status)
    }

    @Test
    fun `a stuck and a dormant agent keep their flags`() = runTest {
        val body = fixture()
            .replace("\"stuck\": false", "\"stuck\": true")
            .replace(CODEX_DORMANT, "\"dormant\": true$1")

        val agents = loaded(repository(FixtureStrideApi(mapOf(AGENTS to body)))).agents

        assertEquals(listOf(true, true), agents.map { it.stuck })
        assertEquals(listOf(false, true), agents.map { it.dormant })
    }

    @Test
    fun `an agent never active has no time`() = runTest {
        val body = fixture().replace("\"last_active_at\": \"2026-11-20T07:02:40Z\"", "\"last_active_at\": null")

        val agents = loaded(repository(FixtureStrideApi(mapOf(AGENTS to body)))).agents

        assertNull(agents[1].lastActiveAt)
    }

    @Test
    fun `a goal's counts below 0 read as 0`() = runTest {
        val body = fixture()
            .replace("\"total\": 9", "\"total\": -9")
            .replace("\"completed\": 4", "\"completed\": -4")
            .replace("\"doing\": 1", "\"doing\": -1")
            .replace("\"review\": 1", "\"review\": -1")
            .replace("\"blocked\": 0", "\"blocked\": -2")

        val goal = loaded(repository(FixtureStrideApi(mapOf(AGENTS to body)))).goals.single()

        assertEquals(AgentGoalCounts(total = 0, completed = 0, doing = 0, review = 0, blocked = 0), goal.counts)
    }

    @Test
    fun `a goal whose hook failed says so`() = runTest {
        val body = fixture().replace("\"hook_failed\": false", "\"hook_failed\": true")

        val goal = loaded(repository(FixtureStrideApi(mapOf(AGENTS to body)))).goals.single()

        assertEquals(true, goal.hookFailed)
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
        assertEquals(listOf("Claude Opus 4.6", "Codex"), kept?.roster?.agents?.map { it.name })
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
        val load = repository(FixtureStrideApi(unreachable = setOf(AGENTS))).load { _, _ -> true }

        assertEquals(DecisionLoad.Failed(DecisionError.UNREACHABLE), load)
    }

    @Test
    fun `a body the app cannot read is refused and shows nothing`() = runTest {
        var shown = false

        val load = repository(FixtureStrideApi(mapOf(AGENTS to "{\"data\": {}}"))).load { _, _ ->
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
    fun `each push of the agents is shown and cached`() = runTest {
        val repository = repository()
        channel.push(LiveTopic.AGENTS, LiveUpdate.Agents(roster(fixture().replace("Codex", "Cursor"))))

        repository.live().test {
            assertEquals(listOf("Claude Opus 4.6", "Cursor"), awaitItem().agents.map { it.name })
        }

        assertEquals(
            listOf("Claude Opus 4.6", "Cursor"),
            succeeds {
                repository.cached()
            }?.roster?.agents?.map { it.name }
        )
    }

    @Test
    fun `a push of the decisions is not the agents`() = runTest {
        channel.push(LiveTopic.AGENTS, LiveUpdate.Decisions(decisions()))
        channel.push(LiveTopic.AGENTS, LiveUpdate.Agents(roster(fixture().replace("Codex", "Aider"))))

        repository().live().test {
            assertEquals("Aider", awaitItem().agents[1].name)
        }
    }

    @Test
    fun `a push on the inbox is not the agents`() = runTest {
        channel.push(LiveTopic.INBOX, LiveUpdate.Agents(roster(fixture().replace("Codex", "Inbox"))))
        channel.push(LiveTopic.AGENTS, LiveUpdate.Agents(roster(fixture().replace("Codex", "Aider"))))

        repository().live().test {
            assertEquals("Aider", awaitItem().agents[1].name)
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

    private suspend fun loaded(repository: AgentRepository): AgentRoster {
        var shown: AgentRoster? = null
        val load = repository.load { roster, _ ->
            shown = roster
            true
        }
        assertEquals(DecisionLoad.Loaded, load)
        return requireNotNull(shown)
    }

    private fun repository(
        api: FixtureStrideApi = FixtureStrideApi(),
        cache: Cache = rule.cache(),
        network: Flow<Boolean> = emptyFlow()
    ): AgentRepository = AgentRepository(
        api = api,
        cache = cache,
        channel = channel,
        network = network,
        clock = Clock.fixed(NOW, ZoneOffset.UTC)
    )

    private fun <T> TestScope.listen(flow: Flow<T>): List<T> {
        val seen = mutableListOf<T>()
        backgroundScope.launch { flow.collect { seen += it } }
        runCurrent()
        return seen
    }

    private fun fixture(): String = requireNotNull(javaClass.getResource("/$AGENTS.json")) {
        "no $AGENTS fixture"
    }.readText()

    private fun roster(body: String): MeAgents = strideJson.decodeFromString(MeAgentsResponse.serializer(), body).data

    private fun decisions(): DecisionList {
        val body = requireNotNull(javaClass.getResource("/listMyDecisions.json")) { "no decisions fixture" }.readText()
        return strideJson.decodeFromString(DecisionListResponse.serializer(), body).data
    }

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
        const val AGENTS = "listMyAgents"
        val NOW: Instant = CacheRule.NOW

        /** Codex's dormant flag, the one followed by its own last-active time. */
        val CODEX_DORMANT = Regex("\"dormant\": false(,\\s*\"last_active_at\": \"2026-11-20T07)")
    }
}
