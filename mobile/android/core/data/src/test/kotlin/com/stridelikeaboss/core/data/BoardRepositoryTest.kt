package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.time.Clock
import java.time.Instant
import java.time.ZoneOffset
import java.util.concurrent.Executors
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Each answer the real client can give the boards list and a column read, what the screen gets, and what the cache keeps. */
@RunWith(AndroidJUnit4::class)
class BoardRepositoryTest {
    @get:Rule
    internal val rule = CacheRule()

    private val server = MockWebServer()
    private val update = AppUpdateState { url -> "link:$url" }
    private val fixtures = FixtureStrideApi()
    private lateinit var io: ExecutorCoroutineDispatcher
    private lateinit var cache: Cache

    @Before
    fun start() {
        server.start()
        io = Executors.newFixedThreadPool(2).asCoroutineDispatcher()
        cache = rule.cache()
    }

    @After
    fun stop() {
        io.close()
        server.close()
    }

    @Test
    fun `the boards list maps each board`() = runTest {
        server.enqueue(answer(200, fixture("listMyBoards")))
        var shown: List<Board>? = null

        val result = repository().boards { boards, _ ->
            shown = boards
            true
        }

        assertEquals(BoardLoad.Loaded, result)
        val board = requireNotNull(shown).single()
        assertEquals(Board(12, "Stride Development", false, BoardGroup.Workspace(3, "Engineering"), COUNTS, 1), board)
        assertEquals("/api/me/boards", server.takeRequest().url.encodedPath)
    }

    @Test
    fun `a read-only board says so`() = runTest {
        server.enqueue(answer(200, fixture("listMyBoards").replace("\"owner\"", "\"read_only\"")))

        assertEquals(true, loadBoards().single().readOnly)
    }

    @Test
    fun `an access the app does not know reads as read-only`() = runTest {
        server.enqueue(answer(200, fixture("listMyBoards").replace("\"owner\"", "\"admin\"")))

        assertEquals(true, loadBoards().single().readOnly)
    }

    @Test
    fun `a modify board can change`() = runTest {
        server.enqueue(answer(200, fixture("listMyBoards").replace("\"owner\"", "\"modify\"")))

        assertEquals(false, loadBoards().single().readOnly)
    }

    @Test
    fun `a personal board files under personal`() = runTest {
        server.enqueue(
            answer(200, fixture("listMyBoards").replace("\"group\": \"workspace\"", "\"group\": \"personal\""))
        )

        assertEquals(BoardGroup.Personal, loadBoards().single().group)
    }

    @Test
    fun `a board shared from another organization files under shared`() = runTest {
        server.enqueue(answer(200, shared()))

        assertEquals(BoardGroup.Shared, loadBoards().single().group)
    }

    @Test
    fun `a workspace board with no workspace files under shared`() = runTest {
        server.enqueue(answer(200, fixture("listMyBoards").replace(WORKSPACE, "\"workspace\": null")))

        assertEquals(BoardGroup.Shared, loadBoards().single().group)
    }

    @Test
    fun `a boards list the screen showed is kept with its fetch time`() = runTest {
        server.enqueue(answer(200, fixture("listMyBoards")))

        repository().boards { _, _ -> true }

        val kept = requireNotNull(repository().cachedBoards())
        assertEquals(12, kept.boards.single().id)
        assertEquals(NOW, kept.fetchedAt)
    }

    @Test
    fun `a boards list the screen did not show is not kept`() = runTest {
        server.enqueue(answer(200, fixture("listMyBoards")))

        repository().boards { _, _ -> false }

        assertNull(repository().cachedBoards())
    }

    @Test
    fun `a boards list refused by the server fails and keeps the cached list`() = runTest {
        keepBoards()
        server.enqueue(answer(403, """{"error":"plan_required"}"""))

        assertEquals(BoardLoad.Failed, repository().boards { _, _ -> true })
        assertNotNull(repository().cachedBoards())
    }

    @Test
    fun `a boards list with no server fails`() = runTest {
        server.close()

        assertEquals(BoardLoad.Failed, repository().boards { _, _ -> true })
    }

    @Test
    fun `a boards list with no body fails`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(BoardLoad.Failed, repository().boards { _, _ -> true })
    }

    @Test
    fun `a boards list that needs an update fails and asks for it`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(BoardLoad.Failed, repository().boards { _, _ -> true })
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a boards list whose sign-in cannot be refreshed shows nothing and keeps no copy`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))
        var shown = false
        val repository = repository()

        val result = repository.boards { _, _ ->
            shown = true
            true
        }

        assertEquals(BoardLoad.Failed, result)
        assertEquals(2, server.requestCount)
        assertFalse(shown)
        assertNull(repository.cachedBoards())
    }

    @Test
    fun `a boards list answered 406 fails and keeps the cached list`() = runTest {
        keepBoards()
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))

        assertEquals(BoardLoad.Failed, repository().boards { _, _ -> true })
        assertNotNull(repository().cachedBoards())
    }

    @Test
    fun `a boards list answered 429 fails and keeps the cached list`() = runTest {
        keepBoards()
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertEquals(BoardLoad.Failed, repository().boards { _, _ -> true })
        assertNotNull(repository().cachedBoards())
    }

    @Test
    fun `a column maps its cards and keeps parent_id and the goals list`() = runTest {
        server.enqueue(answer(200, fixture("getMyBoardColumn")))
        var shown: ColumnPage? = null

        val result = repository().column(BOARD, BoardColumn.BACKLOG, 1) { page, _ ->
            shown = page
            true
        }

        assertEquals(ColumnLoad.Loaded, result)
        val page = requireNotNull(shown)
        assertEquals(FIRST_CARD, page.cards.first())
        assertEquals(listOf(BoardGoal(4790, "G88", "Ship the Stride app", 2, 7)), page.goals)
        assertEquals(2, page.total)
        assertNull(page.nextPage)
        assertEquals("/api/me/boards/12/columns/Backlog", server.takeRequest().url.encodedPath)
    }

    @Test
    fun `a captured card with nothing filled reads zero counts and no label`() = runTest {
        server.enqueue(answer(200, fixture("getMyBoardColumn")))

        val card = loadColumn(1).cards.last()

        assertEquals(listOf(0, null, null), listOf(card.securityCount, card.label, card.parentId))
    }

    @Test
    fun `a later page asks for its number`() = runTest {
        server.enqueue(answer(200, fixture("getMyBoardColumn")))

        loadColumn(2)

        assertEquals("2", server.takeRequest().url.queryParameter("page"))
    }

    @Test
    fun `a first page the screen showed is kept with parent_id and the goals list`() = runTest {
        server.enqueue(answer(200, fixture("getMyBoardColumn")))

        loadColumn(1)

        val kept = requireNotNull(repository().cachedColumn(BOARD, BoardColumn.BACKLOG))
        assertEquals(FIRST_CARD, kept.page.cards.first())
        assertEquals("G88", kept.page.goals.single().identifier)
        assertEquals(NOW, kept.fetchedAt)
    }

    @Test
    fun `a later page is not kept`() = runTest {
        server.enqueue(answer(200, fixture("getMyBoardColumn")))

        loadColumn(2)

        assertNull(repository().cachedColumn(BOARD, BoardColumn.BACKLOG))
    }

    @Test
    fun `a column the screen did not show is not kept`() = runTest {
        server.enqueue(answer(200, fixture("getMyBoardColumn")))

        repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> false }

        assertNull(repository().cachedColumn(BOARD, BoardColumn.BACKLOG))
    }

    @Test
    fun `a 404 for a board the list no longer has says it is gone and forgets it`() = runTest {
        keepBoards()
        cache.store(fixtures.getMyBoardColumn(BOARD, "Backlog"), CacheKey.boardColumn(BOARD, "Backlog"), cache.epoch())
        server.enqueue(answer(404, """{"error":"Not Found"}"""))
        server.enqueue(answer(200, NO_BOARDS))

        val result = repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> error("a 404 shows nothing") }

        assertEquals(ColumnLoad.Gone, result)
        assertNull(repository().cachedColumn(BOARD, BoardColumn.BACKLOG))
        assertEquals(emptyList<Board>(), repository().cachedBoards()?.boards)
    }

    @Test
    fun `a 404 for a board the list still has fails and keeps the cached column`() = runTest {
        keepBoards()
        cache.store(fixtures.getMyBoardColumn(BOARD, "Backlog"), CacheKey.boardColumn(BOARD, "Backlog"), cache.epoch())
        server.enqueue(answer(404, """{"error":"Not Found"}"""))
        server.enqueue(answer(200, fixture("listMyBoards")))

        val result = repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> error("a 404 shows nothing") }

        assertEquals(ColumnLoad.Failed, result)
        assertNotNull(repository().cachedColumn(BOARD, BoardColumn.BACKLOG))
        assertEquals(1, repository().cachedBoards()?.boards?.size)
    }

    @Test
    fun `a 404 whose boards list fails keeps the cached column`() = runTest {
        cache.store(fixtures.getMyBoardColumn(BOARD, "Backlog"), CacheKey.boardColumn(BOARD, "Backlog"), cache.epoch())
        server.enqueue(answer(404, """{"error":"Not Found"}"""))
        server.enqueue(answer(403, """{"error":"Forbidden"}"""))

        val result = repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> error("a 404 shows nothing") }

        assertEquals(ColumnLoad.Failed, result)
        assertNotNull(repository().cachedColumn(BOARD, BoardColumn.BACKLOG))
    }

    @Test
    fun `a 403 fails and keeps the cached column`() = runTest {
        cache.store(fixtures.getMyBoardColumn(BOARD, "Backlog"), CacheKey.boardColumn(BOARD, "Backlog"), cache.epoch())
        server.enqueue(answer(403, """{"error":"plan_required"}"""))

        assertEquals(ColumnLoad.Failed, repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> true })
        assertNotNull(repository().cachedColumn(BOARD, BoardColumn.BACKLOG))
    }

    @Test
    fun `a 400 fails`() = runTest {
        server.enqueue(answer(400, """{"error":"Bad Request"}"""))

        assertEquals(ColumnLoad.Failed, repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> true })
    }

    @Test
    fun `a column that needs an update fails and asks for it`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(ColumnLoad.Failed, repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> true })
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a column whose sign-in cannot be refreshed shows nothing and keeps no copy`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))
        var shown = false
        val repository = repository()

        val result = repository.column(BOARD, BoardColumn.BACKLOG, 1) { _, _ ->
            shown = true
            true
        }

        assertEquals(ColumnLoad.Failed, result)
        assertEquals(2, server.requestCount)
        assertFalse(shown)
        assertNull(repository.cachedColumn(BOARD, BoardColumn.BACKLOG))
    }

    @Test
    fun `a column answered 406 fails and keeps the cached column`() = runTest {
        cache.store(fixtures.getMyBoardColumn(BOARD, "Backlog"), CacheKey.boardColumn(BOARD, "Backlog"), cache.epoch())
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))

        assertEquals(ColumnLoad.Failed, repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> true })
        assertNotNull(repository().cachedColumn(BOARD, BoardColumn.BACKLOG))
    }

    @Test
    fun `a column answered 429 fails and keeps the cached column`() = runTest {
        cache.store(fixtures.getMyBoardColumn(BOARD, "Backlog"), CacheKey.boardColumn(BOARD, "Backlog"), cache.epoch())
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertEquals(ColumnLoad.Failed, repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> true })
        assertNotNull(repository().cachedColumn(BOARD, BoardColumn.BACKLOG))
    }

    @Test
    fun `a column with no body fails`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(ColumnLoad.Failed, repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> true })
    }

    @Test
    fun `a column with no server fails`() = runTest {
        server.close()

        assertEquals(ColumnLoad.Failed, repository().column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> true })
    }

    @Test
    fun `a cache that cannot open still shows the column and has no copy`() = runTest {
        server.enqueue(answer(200, fixture("getMyBoardColumn")))
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })
        var shown: ColumnPage? = null

        val result = succeeds {
            repository(shut).column(BOARD, BoardColumn.BACKLOG, 1) { page, _ ->
                shown = page
                true
            }
        }

        assertEquals(ColumnLoad.Loaded, result)
        assertEquals(2, shown?.cards?.size)
        assertNull(succeeds { repository(shut).cachedColumn(BOARD, BoardColumn.BACKLOG) })
    }

    @Test
    fun `a 404 says gone when the cache cannot open`() = runTest {
        server.enqueue(answer(404, """{"error":"Not Found"}"""))
        server.enqueue(answer(200, NO_BOARDS))
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        val result = succeeds { repository(shut).column(BOARD, BoardColumn.BACKLOG, 1) { _, _ -> true } }

        assertEquals(ColumnLoad.Gone, result)
    }

    @Test
    fun `a cache that cannot open still shows the boards list`() = runTest {
        server.enqueue(answer(200, fixture("listMyBoards")))
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        val result = succeeds { repository(shut).boards { _, _ -> true } }

        assertEquals(BoardLoad.Loaded, result)
        assertNull(succeeds { repository(shut).cachedBoards() })
    }

    private suspend fun loadBoards(): List<Board> {
        var shown: List<Board>? = null
        repository().boards { boards, _ ->
            shown = boards
            true
        }
        return requireNotNull(shown)
    }

    private suspend fun loadColumn(page: Int): ColumnPage {
        var shown: ColumnPage? = null
        repository().column(BOARD, BoardColumn.BACKLOG, page) { answer, _ ->
            shown = answer
            true
        }
        return requireNotNull(shown)
    }

    private fun repository(cache: Cache = this.cache): BoardRepository = BoardRepository(
        api = client(),
        cache = cache,
        network = flowOf(true),
        clock = Clock.fixed(NOW, ZoneOffset.UTC)
    )

    private fun client(): StrideApi = ApiClient.create(
        baseUrl = server.url("/").toString(),
        version = AppVersion.of("1.2.3", 42),
        tokens = StoredTokens,
        update = update,
        cleanups = emptySet(),
        io = io
    )

    private suspend fun keepBoards() {
        cache.store(fixtures.listMyBoards(), CacheKey.boards, cache.epoch())
    }

    /** A signed-in pair that no request here refreshes. */
    private object StoredTokens : SessionTokens {
        override suspend fun read(): TokenPair = TokenPair("example-access", "example-refresh")

        @SessionWriter
        override suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean = false

        @SessionWriter
        override suspend fun clear() = Unit
    }

    private companion object {
        const val BOARD = 12
        const val NO_BOARDS = """{"data":[]}"""
        val NOW: Instant = Instant.parse("2026-12-11T10:00:00Z")
        val COUNTS = mapOf(
            BoardColumn.BACKLOG to 5,
            BoardColumn.READY to 0,
            BoardColumn.DOING to 1,
            BoardColumn.REVIEW to 1,
            BoardColumn.DONE to 40
        )
        val FIRST_CARD = BoardCard(
            id = 4812,
            identifier = "W2701",
            title = "Add the member table",
            priority = "high",
            parentId = 4790,
            label = BoardLabel("frontend", LabelColor.BLUE),
            criteriaCount = 3,
            keyFilesCount = 2,
            securityCount = 2
        )
        const val WORKSPACE = """"workspace": {
        "id": 3,
        "name": "Engineering",
        "slug": "engineering"
      }"""
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""

        fun shared(): String = fixture("listMyBoards")
            .replace("\"group\": \"workspace\"", "\"group\": \"shared\"")
            .replace(WORKSPACE, "\"workspace\": null")

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(operationId: String): String =
            checkNotNull(BoardRepositoryTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }
    }
}
