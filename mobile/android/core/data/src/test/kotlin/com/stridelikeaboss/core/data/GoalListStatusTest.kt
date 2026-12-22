package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import java.time.Clock
import java.time.ZoneOffset
import java.util.concurrent.Executors
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The goals list's request and its contract statuses through the real client, and what the screen is told. */
@RunWith(AndroidJUnit4::class)
class GoalListStatusTest {
    @get:Rule
    internal val rule = CacheRule()

    private val server = MockWebServer()
    private val update = AppUpdateState { url -> "link:$url" }
    private lateinit var io: ExecutorCoroutineDispatcher
    private var shown = false

    @Before
    fun start() {
        server.start()
        io = Executors.newFixedThreadPool(2).asCoroutineDispatcher()
    }

    @After
    fun stop() {
        io.close()
        server.close()
    }

    @Test
    fun `a 401 whose sign-in cannot be refreshed shows nothing and keeps no copy`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.UNREACHABLE), load(repository))
        assertEquals(2, server.requestCount)
        assertFalse(shown)
        assertNull(repository.cached(GoalsFilter.OPEN))
    }

    @Test
    fun `a 403 plan_required is refused and shows nothing`() = runTest {
        server.enqueue(answer(403, """{"error":"plan_required"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertFalse(shown)
        assertNull(repository.cached(GoalsFilter.OPEN))
    }

    @Test
    fun `a 400 is refused and shows nothing`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertFalse(shown)
        assertNull(repository.cached(GoalsFilter.OPEN))
    }

    @Test
    fun `a 422 invalid filter is refused and shows nothing`() = runTest {
        server.enqueue(answer(422, """{"error":"invalid_filter"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertFalse(shown)
        assertNull(repository.cached(GoalsFilter.OPEN))
    }

    @Test
    fun `a 406 is refused and shows nothing`() = runTest {
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertFalse(shown)
        assertNull(repository.cached(GoalsFilter.OPEN))
    }

    @Test
    fun `a 429 is refused once, not asked again, and shows nothing`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertEquals(1, server.requestCount)
        assertFalse(shown)
        assertNull(repository.cached(GoalsFilter.OPEN))
    }

    @Test
    fun `a 426 is refused and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository()))
        assertFalse(shown)
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a 200 with no body is refused and shows nothing`() = runTest {
        server.enqueue(answer(200, ""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertFalse(shown)
        assertNull(repository.cached(GoalsFilter.OPEN))
    }

    @Test
    fun `a 200 with no goals is shown and kept`() = runTest {
        server.enqueue(answer(200, NO_GOALS))
        val repository = repository()

        assertEquals(DecisionLoad.Loaded, load(repository))
        assertEquals(emptyList<ListedGoal>(), repository.cached(GoalsFilter.OPEN)?.page?.goals)
    }

    @Test
    fun `Open asks the server for open`() = runTest {
        assertEquals("open" to "1", asked(GoalsFilter.OPEN, 1))
    }

    @Test
    fun `Done asks the server for done`() = runTest {
        assertEquals("done" to "1", asked(GoalsFilter.DONE, 1))
    }

    @Test
    fun `No target asks the server for no_target and its page`() = runTest {
        assertEquals("no_target" to "3", asked(GoalsFilter.NO_TARGET, 3))
    }

    /** The filter and page the server was asked for. */
    private suspend fun asked(filter: GoalsFilter, page: Int): Pair<String?, String?> {
        server.enqueue(answer(200, NO_GOALS))
        repository().load(filter, page) { _, _ -> true }
        val url = server.takeRequest().url
        assertEquals("/api/me/goals", url.encodedPath)
        return url.queryParameter("filter") to url.queryParameter("page")
    }

    private suspend fun load(repository: GoalListRepository): DecisionLoad = repository.load(GoalsFilter.OPEN, 1) {
            _,
            _
        ->
        shown = true
        true
    }

    private fun repository(): GoalListRepository = GoalListRepository(
        api = ApiClient.create(
            baseUrl = server.url("/").toString(),
            version = AppVersion.of("1.2.3", 42),
            tokens = StoredTokens,
            update = update,
            cleanups = emptySet(),
            io = io
        ),
        cache = rule.cache(),
        network = emptyFlow(),
        clock = Clock.fixed(CacheRule.NOW, ZoneOffset.UTC)
    )

    /** A signed-in pair that no request here refreshes. */
    private object StoredTokens : SessionTokens {
        override suspend fun read(): TokenPair = TokenPair("example-access", "example-refresh")

        @SessionWriter
        override suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean = false

        @SessionWriter
        override suspend fun clear() = Unit
    }

    private companion object {
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""

        const val NO_GOALS =
            """{"data":{"goals":[],"filter":"open","filters":{"open":0,"done":0,"no_target":0},""" +
                """"page":1,"per_page":100,"total":0,"next_page":null}}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()
    }
}
