package com.stridelikeaboss.core.data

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
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Each answer the real client can give `GET /api/me/reviews/:id/files/:index`, what the screen gets, and what the cache keeps. */
@RunWith(AndroidJUnit4::class)
class ReviewFileRepositoryTest {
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
    fun `a 200 maps the file the screen shows`() = runTest {
        server.enqueue(answer(200, file(index = 0, path = FIRST)))
        val shown = mutableListOf<ShownReviewFile>()

        val result = repository().load(TARGET, { true }) { file -> shown.add(file) }

        assertEquals(ReviewFileLoad.Loaded, result)
        val diff = shown.single().diff
        assertEquals(FIRST, diff.path)
        assertEquals(DiffLanguage.ELIXIR, diff.language)
        assertEquals(ReviewDiffLine("del", 2, null, diff.lines[2].spans), diff.lines[2])
        assertEquals(ReviewDiffSpan("defmodule", "keyword"), diff.lines[1].spans.first())
        assertEquals(ReviewFileNote(3, true, "minor", "security", NOTE), diff.notes.first())
        assertEquals(null, shown.single().moved)
        assertEquals(NOW, shown.single().fetchedAt)
    }

    @Test
    fun `the file is asked for by its index and files version`() = runTest {
        server.enqueue(answer(200, file(index = 0, path = FIRST)))

        repository().load(TARGET, { true }) { true }

        val request = server.takeRequest()
        assertEquals("/api/me/reviews/$TASK/files/0", request.url.encodedPath)
        assertEquals(VERSION, request.url.queryParameter("files_version"))
    }

    @Test
    fun `a file the screen showed is kept with its fetch time`() = runTest {
        keepReview()
        server.enqueue(answer(200, file(index = 0, path = FIRST)))
        val repository = repository()

        repository.load(TARGET, { true }) { true }

        val kept = requireNotNull(repository.cached(TARGET))
        assertEquals(FIRST, kept.diff.path)
        assertEquals(NOW, kept.fetchedAt)
    }

    @Test
    fun `a file the screen did not show is not kept`() = runTest {
        keepReview()
        server.enqueue(answer(200, file(index = 0, path = FIRST)))
        val repository = repository()

        repository.load(TARGET, { true }) { false }

        assertNull(repository.cached(TARGET))
    }

    @Test
    fun `a file whose review is not cached shows and is not kept`() = runTest {
        server.enqueue(answer(200, file(index = 0, path = FIRST)))
        var shown = false
        val repository = repository()

        val result = repository.load(TARGET, { true }) {
            shown = true
            true
        }

        assertEquals(ReviewFileLoad.Loaded, result)
        assertEquals(true, shown)
        assertNull(repository.cached(TARGET))
    }

    @Test
    fun `a file answer that set out before its review was forgotten is shown and not kept`() = runTest {
        keepReview()
        var shown = false
        val repository = repository(FixtureStrideApi(onCall = { forgetAndKeepReviewBlocking() }))

        val result = repository.load(TARGET, { true }) {
            shown = true
            true
        }

        assertEquals(ReviewFileLoad.Loaded, result)
        assertEquals(true, shown)
        assertNull(repository.cached(TARGET))
        assertNotNull(cache.cached(CacheKey.review(TASK)))
    }

    @Test
    fun `a forgotten review drops its cached diffs`() = runTest {
        keepReview()
        server.enqueue(answer(200, file(index = 0, path = FIRST)))
        val repository = repository()
        repository.load(TARGET, { true }) { true }

        cache.forgetReview(TASK)

        assertNull(repository.cached(TARGET))
    }

    @Test
    fun `cached reads no file of another files version`() = runTest {
        keepReview()
        server.enqueue(answer(200, file(index = 0, path = FIRST)))
        val repository = repository()
        repository.load(TARGET, { true }) { true }

        assertNull(repository.cached(TARGET.copy(filesVersion = "v2")))
    }

    @Test
    fun `a 404 is gone and keeps the cached review`() = runTest {
        keepReview()
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        val result = repository().load(TARGET, { true }) { error("a 404 shows nothing") }

        assertEquals(ReviewFileLoad.Gone, result)
        assertNotNull(cache.cached(CacheKey.review(TASK)))
    }

    @Test
    fun `a 409 reloads the review and asks once more for the same path`() = runTest {
        keepReview()
        server.enqueue(answer(409, FILES_CHANGED))
        server.enqueue(answer(200, movedReview()))
        server.enqueue(answer(200, file(index = 1, path = FIRST, version = "v2")))
        val shown = mutableListOf<ShownReviewFile>()

        val result = repository().load(TARGET, { true }) { file -> shown.add(file) }

        assertEquals(ReviewFileLoad.Loaded, result)
        val moved = requireNotNull(shown.single().moved)
        assertEquals(TARGET.copy(index = 1, filesVersion = "v2"), moved.target)
        assertEquals(listOf(SECOND, FIRST), moved.files.map { it.path }.take(2))
        server.takeRequest()
        assertEquals("/api/me/reviews/$TASK", server.takeRequest().url.encodedPath)
        val again = server.takeRequest()
        assertEquals("/api/me/reviews/$TASK/files/1", again.url.encodedPath)
        assertEquals("v2", again.url.queryParameter("files_version"))
    }

    @Test
    fun `a file kept after a 409 replaces the older version's files`() = runTest {
        val old = keepReviewAndFile()
        server.enqueue(answer(409, FILES_CHANGED))
        server.enqueue(answer(200, movedReview()))
        server.enqueue(answer(200, file(index = 1, path = FIRST, version = "v2")))
        val repository = repository()

        repository.load(TARGET, { true }) { true }

        assertNull(cache.cached(old))
        assertNotNull(repository.cached(TARGET.copy(index = 1, filesVersion = "v2")))
    }

    @Test
    fun `a 409 whose reloaded review lacks the path is gone`() = runTest {
        server.enqueue(answer(409, FILES_CHANGED))
        server.enqueue(answer(200, fixture("getMyReview")))

        val result = repository().load(TARGET.copy(path = "lib/gone.ex"), { true }) { error("nothing shows") }

        assertEquals(ReviewFileLoad.Gone, result)
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a second 409 is gone and asks no third time`() = runTest {
        server.enqueue(answer(409, FILES_CHANGED))
        server.enqueue(answer(200, fixture("getMyReview")))
        server.enqueue(answer(409, FILES_CHANGED))

        val result = repository().load(TARGET, { true }) { error("nothing shows") }

        assertEquals(ReviewFileLoad.Gone, result)
        assertEquals(3, server.requestCount)
    }

    @Test
    fun `a 404 after the reload is gone`() = runTest {
        server.enqueue(answer(409, FILES_CHANGED))
        server.enqueue(answer(200, fixture("getMyReview")))
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        assertEquals(ReviewFileLoad.Gone, repository().load(TARGET, { true }) { error("nothing shows") })
    }

    @Test
    fun `a failure after the reload says where the file moved`() = runTest {
        server.enqueue(answer(409, FILES_CHANGED))
        server.enqueue(answer(200, movedReview()))
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        val result = repository().load(TARGET, { true }) { error("nothing shows") }

        val failed = result as ReviewFileLoad.Failed
        assertEquals(DecisionError.REFUSED, failed.error)
        assertEquals(TARGET.copy(index = 1, filesVersion = "v2"), failed.moved?.target)
    }

    @Test
    fun `a 409 whose review is gone forgets it and is gone`() = runTest {
        keepReviewAndFile()
        server.enqueue(answer(409, FILES_CHANGED))
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        assertEquals(ReviewFileLoad.Gone, repository().load(TARGET, { true }) { error("nothing shows") })
        assertNull(cache.cached(CacheKey.review(TASK)))
    }

    @Test
    fun `a 409 whose review reload is refused fails`() = runTest {
        server.enqueue(answer(409, FILES_CHANGED))
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        assertEquals(
            ReviewFileLoad.Failed(DecisionError.REFUSED),
            repository().load(TARGET, { true }) { error("nothing shows") }
        )
    }

    @Test
    fun `a 409 with any body reloads as files changed`() = runTest {
        server.enqueue(answer(409, """{"error":"conflict"}"""))
        server.enqueue(answer(200, fixture("getMyReview")))
        server.enqueue(answer(200, file(index = 0, path = FIRST)))

        assertEquals(ReviewFileLoad.Loaded, repository().load(TARGET, { true }) { true })
        assertEquals(3, server.requestCount)
    }

    @Test
    fun `a reload for a screen that moved on stores no review`() = runTest {
        server.enqueue(answer(409, FILES_CHANGED))
        server.enqueue(answer(200, fixture("getMyReview")))
        server.enqueue(answer(200, file(index = 0, path = FIRST)))

        repository().load(TARGET, { false }) { false }

        assertNull(cache.cached(CacheKey.review(TASK)))
    }

    @Test
    fun `a 403 is refused and keeps the cached file`() = runTest {
        keepReviewAndFile()
        server.enqueue(answer(403, """{"error":"forbidden"}"""))
        val repository = repository()

        assertEquals(ReviewFileLoad.Failed(DecisionError.REFUSED), repository.load(TARGET, { true }) { true })
        assertNotNull(repository.cached(TARGET))
    }

    @Test
    fun `a 400 is refused`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(ReviewFileLoad.Failed(DecisionError.REFUSED), repository().load(TARGET, { true }) { true })
    }

    @Test
    fun `a 422 is refused`() = runTest {
        server.enqueue(answer(422, """{"error":"invalid"}"""))

        assertEquals(ReviewFileLoad.Failed(DecisionError.REFUSED), repository().load(TARGET, { true }) { true })
    }

    @Test
    fun `a 426 is refused and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(ReviewFileLoad.Failed(DecisionError.REFUSED), repository().load(TARGET, { true }) { true })
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a file whose sign-in cannot be refreshed shows nothing and keeps no copy`() = runTest {
        keepReview()
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))
        var shown = false
        val repository = repository()

        val load = repository.load(TARGET, { true }) {
            shown = true
            true
        }

        assertEquals(ReviewFileLoad.Failed(DecisionError.UNREACHABLE), load)
        assertEquals(false, shown)
        assertNull(repository.cached(TARGET))
    }

    @Test
    fun `a 200 with no body is refused`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(ReviewFileLoad.Failed(DecisionError.REFUSED), repository().load(TARGET, { true }) { true })
    }

    @Test
    fun `a body missing a required field is refused`() = runTest {
        server.enqueue(answer(200, """{"data":{"path":"lib/a.ex"}}"""))

        assertEquals(ReviewFileLoad.Failed(DecisionError.REFUSED), repository().load(TARGET, { true }) { true })
    }

    @Test
    fun `no server is unreachable and keeps the cached file`() = runTest {
        keepReviewAndFile()
        server.close()
        val repository = repository()

        assertEquals(ReviewFileLoad.Failed(DecisionError.UNREACHABLE), repository.load(TARGET, { true }) { true })
        assertNotNull(repository.cached(TARGET))
    }

    @Test
    fun `an unknown language line kind or class maps to what this build knows`() = runTest {
        val body = file(index = 0, path = FIRST)
            .replace("\"elixir\"", "\"rust\"")
            .replace("\"hunk\"", "\"moved\"")
            .replace("\"defmodule\"", "\"fn\"")
            .replace("\"keyword\"", "\"macro\"")
        server.enqueue(answer(200, body))
        val shown = mutableListOf<ShownReviewFile>()

        repository().load(TARGET, { true }) { file -> shown.add(file) }

        val diff = shown.single().diff
        assertEquals(DiffLanguage.OTHER, diff.language)
        assertEquals("unknown_default_open_api", diff.lines.first().kind)
        assertEquals("unknown_default_open_api", diff.lines[1].spans.first().highlight)
    }

    private fun repository(api: StrideApi = client()): ReviewFileRepository {
        val clock = Clock.fixed(NOW, ZoneOffset.UTC)
        return ReviewFileRepository(
            api = api,
            cache = cache,
            reviews = ReviewRepository(api, cache, flowOf(true), clock),
            network = flowOf(true),
            clock = clock
        )
    }

    private fun client(): StrideApi = ApiClient.create(
        baseUrl = server.url("/").toString(),
        version = AppVersion.of("1.2.3", 42),
        tokens = StoredTokens,
        update = update,
        cleanups = emptySet(),
        io = io
    )

    /** Keeps the fixture's review, as the Review screen would have before opening a file. */
    private suspend fun keepReview() {
        cache.store(fixtures.getMyReview(TASK), CacheKey.review(TASK), cache.epoch())
    }

    /** Forgets the review and keeps it again, as a decision and a new visit would between a request and its answer. */
    private fun forgetAndKeepReviewBlocking() {
        kotlinx.coroutines.runBlocking {
            // lesson-ok: a test fake's synchronous hook
            cache.forgetReview(TASK)
            keepReview()
        }
    }

    /** Keeps the review and its first file, as an earlier visit would have. */
    private suspend fun keepReviewAndFile(): CacheKey<*> {
        keepReview()
        val key = CacheKey.reviewFile(TASK, 0, VERSION)
        cache.store(fixtures.getMyReviewFile(TASK, 0, VERSION), key, cache.epoch())
        return key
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
        const val TASK = 4812
        const val VERSION = "v1-2026-11-18T09:30:00Z"
        const val FIRST = "mobile/ios/Stride/SignIn/SignInView.swift"
        const val SECOND = "mobile/ios/StrideTests/SignInViewModelTests.swift"
        const val NOTE = "Interpolates input into a greeting without a length limit."
        val TARGET = ReviewFileTarget(TASK, 0, VERSION, FIRST)
        val NOW: Instant = Instant.parse("2026-12-11T10:00:00Z")
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""
        const val FILES_CHANGED = """{"error":"files_changed","message":"Changed.","files_version":"v2"}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(operationId: String): String =
            checkNotNull(ReviewFileRepositoryTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }

        /** The shared file fixture, as file [index] of the review, at [path] and [version]. */
        fun file(index: Int, path: String, version: String = VERSION): String = fixture("getMyReviewFile")
            .replace("\"index\": 2", "\"index\": $index")
            .replace("lib/example/greeting.ex", path)
            .replace(VERSION, version)

        /** The review after the agent sent a new version: the second file first, the first moved to index 1. */
        fun movedReview(): String = fixture("getMyReview")
            .replace(FIRST, "placeholder-first")
            .replace(SECOND, FIRST)
            .replace("placeholder-first", SECOND)
            .replace(VERSION, "v2")
    }
}
