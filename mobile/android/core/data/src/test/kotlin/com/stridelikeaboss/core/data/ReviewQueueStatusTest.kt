package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import com.stridelikeaboss.core.network.live.LiveState
import com.stridelikeaboss.core.network.live.LiveTopic
import com.stridelikeaboss.core.network.live.LiveUpdate
import com.stridelikeaboss.core.network.live.LiveUpdates
import java.time.Clock
import java.time.ZoneOffset
import java.util.concurrent.Executors
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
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

/** The review queue's contract statuses through the real client, and what the screen is told. */
@RunWith(AndroidJUnit4::class)
class ReviewQueueStatusTest {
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
        assertNull(repository.cached())
    }

    @Test
    fun `a 403 plan_required is refused and shows nothing`() = runTest {
        server.enqueue(answer(403, """{"error":"plan_required"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertFalse(shown)
        assertNull(repository.cached())
    }

    @Test
    fun `a 403 forbidden is refused and shows nothing`() = runTest {
        server.enqueue(answer(403, """{"error":"forbidden"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertFalse(shown)
        assertNull(repository.cached())
    }

    @Test
    fun `a 400 is refused and shows nothing`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertFalse(shown)
        assertNull(repository.cached())
    }

    @Test
    fun `a 406 is refused and shows nothing`() = runTest {
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertFalse(shown)
        assertNull(repository.cached())
    }

    @Test
    fun `a 429 is refused once, not asked again, and shows nothing`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Failed(DecisionError.REFUSED), load(repository))
        assertEquals(1, server.requestCount)
        assertFalse(shown)
        assertNull(repository.cached())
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
        assertNull(repository.cached())
    }

    @Test
    fun `a 200 with an empty queue is shown and kept`() = runTest {
        server.enqueue(answer(200, """{"data":[]}"""))
        val repository = repository()

        assertEquals(DecisionLoad.Loaded, load(repository))
        assertEquals(emptyList<QueuedReview>(), repository.cached()?.queue?.reviews)
    }

    private suspend fun load(repository: ReviewQueueRepository): DecisionLoad = repository.load { _, _ ->
        shown = true
        true
    }

    private fun repository(): ReviewQueueRepository = ReviewQueueRepository(
        api = ApiClient.create(
            baseUrl = server.url("/").toString(),
            version = AppVersion.of("1.2.3", 42),
            tokens = StoredTokens,
            update = update,
            cleanups = emptySet(),
            io = io
        ),
        cache = rule.cache(),
        channel = QuietChannel,
        network = emptyFlow(),
        server = SERVER,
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

    /** A live channel that never pushes. */
    private object QuietChannel : LiveUpdates {
        override val state: MutableStateFlow<LiveState> = MutableStateFlow(LiveState.IDLE)

        override fun updates(topic: LiveTopic): Flow<LiveUpdate> = emptyFlow()
    }

    private companion object {
        const val SERVER = "https://www.stridelikeaboss.com"
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()
    }
}
