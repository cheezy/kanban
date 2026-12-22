package com.stridelikeaboss.core.data

import android.database.sqlite.SQLiteCantOpenDatabaseException
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.util.concurrent.Executors
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.test.runTest
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** What a page's check says for each answer the real client can give, and what it leaves in the cache. */
@RunWith(AndroidJUnit4::class)
class PageCheckRepositoryTest {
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
    fun `a page the server shows is open, asked for as its screen asks`() = runTest {
        val asked = answers(200) { path -> fixture(FIXTURES.getValue(path)) }

        assertEquals(PAGES.associateWith { PageCheck.OPEN }, checks(repository()))
        assertEquals(FIXTURES.keys.toList(), asked)
    }

    @Test
    fun `a check stores nothing`() = runTest {
        answers(200) { path -> fixture(FIXTURES.getValue(path)) }

        checks(repository())

        assertEquals(emptyList<PageKind>(), kept())
    }

    @Test
    fun `an archived task is archived`() = runTest {
        answers(200) { fixture("getMyTask").replace("\"archived_at\": null", ARCHIVED) }

        assertEquals(PageCheck.ARCHIVED, repository().check(PageKind.TASK, ID))
    }

    @Test
    fun `a 404 says gone and forgets the copy kept`() = runTest {
        keepAll()
        answers(404) { """{"error":"Not found"}""" }

        assertEquals(PAGES.associateWith { PageCheck.GONE }, checks(repository()))
        assertEquals(emptyList<PageKind>(), kept())
    }

    @Test
    fun `a 404 says gone when the cache cannot open`() = runTest {
        answers(404) { """{"error":"Not found"}""" }
        val shut = rule.cache(openDatabase = { throw SQLiteCantOpenDatabaseException("unable to open database file") })

        assertEquals(PageCheck.GONE, succeeds { repository(shut).check(PageKind.REVIEW, ID) })
    }

    @Test
    fun `a 403 is forbidden, whatever its body, and keeps the copy`() = runTest {
        keepAll()
        val bodies = listOf("""{"error":"plan_required"}""", """{"error":"forbidden"}""", "")

        val answers = bodies.map { body ->
            answers(403) { body }
            checks(repository())
        }

        assertEquals(bodies.map { PAGES.associateWith { PageCheck.FORBIDDEN } }, answers)
        assertEquals(PAGES, kept())
    }

    @Test
    fun `a refusal that says nothing about the page is no answer and keeps the copy`() = runTest {
        keepAll()
        val codes = listOf(400, 406, 429, 500, 503)

        val answers = codes.associateWith { code ->
            answers(code) { """{"error":"refused"}""" }
            checks(repository())
        }

        assertEquals(codes.associateWith { PAGES.associateWith { PageCheck.UNANSWERED } }, answers)
        assertEquals(PAGES, kept())
    }

    @Test
    fun `a 426 is no answer and asks for the update`() = runTest {
        answers(426) { UPDATE_REQUIRED }

        assertEquals(PageCheck.UNANSWERED, repository().check(PageKind.REVIEW, ID))
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a sign-in that cannot be refreshed is no answer`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertEquals(PageCheck.UNANSWERED, repository().check(PageKind.REVIEW, ID))
    }

    @Test
    fun `a 200 with no body or one that does not decode is no answer`() = runTest {
        val bodies = listOf("", "{}", """{"data":{"title":"Half a page"}}""", "<html>")

        val answers = bodies.associateWith { body ->
            answers(200) { body }
            checks(repository())
        }

        assertEquals(bodies.associateWith { PAGES.associateWith { PageCheck.UNANSWERED } }, answers)
    }

    @Test
    fun `offline there is no answer, and the copy stays`() = runTest {
        keepAll()
        server.close()

        assertEquals(PAGES.associateWith { PageCheck.UNANSWERED }, checks(repository()))
        assertEquals(PAGES, kept())
    }

    @Test
    fun `a board the person's list holds is open`() = runTest {
        val asked = answers(200) { fixture("listMyBoards") }

        assertEquals(PageCheck.OPEN, repository().check(PageKind.BOARD, LISTED_BOARD))
        assertEquals(listOf("/api/me/boards"), asked)
    }

    @Test
    fun `a board the person's list leaves out is gone`() = runTest {
        answers(200) { fixture("listMyBoards") }

        assertEquals(PageCheck.GONE, repository().check(PageKind.BOARD, LISTED_BOARD + 1))
    }

    @Test
    fun `a boards list that did not come is no answer about the board`() = runTest {
        val codes = listOf(403, 404, 429, 500)

        val answers = codes.associateWith { code ->
            answers(code) { """{"error":"refused"}""" }
            repository().check(PageKind.BOARD, LISTED_BOARD)
        }

        assertEquals(codes.associateWith { PageCheck.UNANSWERED }, answers)
    }

    @Test
    fun `offline there is no answer about a board`() = runTest {
        server.close()

        assertEquals(PageCheck.UNANSWERED, repository().check(PageKind.BOARD, LISTED_BOARD))
    }

    /** Answers any request with [code] and what [body] gives for its path, and keeps the paths asked for. */
    private fun answers(code: Int, body: (path: String) -> String): List<String> {
        val asked = mutableListOf<String>()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                asked += request.url.encodedPath
                return answer(code, body(request.url.encodedPath))
            }
        }
        return asked
    }

    private suspend fun checks(repository: PageCheckRepository): Map<PageKind, PageCheck> =
        PAGES.associateWith { kind -> repository.check(kind, ID) }

    /** Keeps the fixtures' pages, as earlier visits would have. */
    private suspend fun keepAll() {
        cache.store(fixtures.getMyReview(ID), CacheKey.review(ID), cache.epoch())
        cache.store(fixtures.getMyTask(ID), CacheKey.task(ID), cache.epoch())
        cache.store(fixtures.getMyGoal(ID), CacheKey.goal(ID), cache.epoch())
        cache.store(fixtures.getMyTarget(ID), CacheKey.target(ID), cache.epoch())
    }

    /** The kinds of page the cache holds a copy of. */
    private suspend fun kept(): List<PageKind> = PAGES.filter { kind ->
        when (kind) {
            PageKind.REVIEW -> cache.cached(CacheKey.review(ID)) != null
            PageKind.TASK -> cache.cached(CacheKey.task(ID)) != null
            PageKind.GOAL -> cache.cached(CacheKey.goal(ID)) != null
            PageKind.TARGET -> cache.cached(CacheKey.target(ID)) != null
            PageKind.BOARD -> false
        }
    }

    private fun repository(cache: Cache = this.cache) = PageCheckRepository(
        api = ApiClient.create(
            baseUrl = server.url("/").toString(),
            version = AppVersion.of("1.2.3", 42),
            tokens = StoredTokens,
            update = update,
            cleanups = emptySet(),
            io = io
        ),
        cache = cache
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
        const val ID = 4812
        const val LISTED_BOARD = 12
        val PAGES = listOf(PageKind.REVIEW, PageKind.TASK, PageKind.GOAL, PageKind.TARGET)
        val FIXTURES = linkedMapOf(
            "/api/me/reviews/$ID" to "getMyReview",
            "/api/me/tasks/$ID" to "getMyTask",
            "/api/me/goals/$ID" to "getMyGoal",
            "/api/me/targets/$ID" to "getMyTarget"
        )
        const val ARCHIVED = "\"archived_at\": \"2026-12-01T08:00:00Z\""
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(operationId: String): String =
            checkNotNull(PageCheckRepositoryTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }
    }
}
