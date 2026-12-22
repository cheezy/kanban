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
import java.time.OffsetDateTime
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

/** Each answer the real client can give `GET /api/me/reviews/:id`, what the screen gets, and what the cache keeps. */
@RunWith(AndroidJUnit4::class)
class ReviewRepositoryTest {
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
    fun `a load maps the review the screen shows`() = runTest {
        server.enqueue(answer(200, fixture("getMyReview")))
        var shown: Review? = null

        val result = repository().load(TASK) { review, _ ->
            shown = review
            true
        }

        assertEquals(ReviewLoad.Loaded, result)
        val review = requireNotNull(shown)
        assertEquals("W101", review.identifier)
        assertEquals(ReviewCriteria(met = 2, count = 2), review.criteria)
        assertEquals(ReviewExploratoryResult(count = null, seeNotesOnWeb = true), review.exploratory)
        assertEquals(listOf(0, 1, null), review.files.map { file -> file.index })
        assertEquals("v1-2026-11-18T09:30:00Z", review.filesVersion)
        assertEquals(listOf("W102", "W103"), review.holdsUp)
        assertEquals("/api/me/reviews/$TASK", server.takeRequest().url.encodedPath)
    }

    @Test
    fun `a load keeps each acceptance criterion in the server's order with its status`() = runTest {
        assertEquals(
            listOf(
                ReviewCriterion("The screen signs a person in", "met"),
                ReviewCriterion("Both themes pass contrast", "met")
            ),
            criteria(fixture("getMyReview"))
        )
    }

    @Test
    fun `a criterion the reviewer left unmarked, or marked in a new way, keeps what the server said`() = runTest {
        val body = fixture("getMyReview")
            .replaceFirst(MET, """"status": null""")
            .replaceFirst(MET, """"status": "partly"""")

        assertEquals(listOf(null, "partly"), criteria(body).map { criterion -> criterion.status })
    }

    @Test
    fun `a criterion with no text keeps its line, so the count and the list agree`() = runTest {
        val body = fixture("getMyReview").replaceFirst(""""The screen signs a person in"""", "null")

        assertEquals(listOf("", "Both themes pass contrast"), criteria(body).map { criterion -> criterion.text })
    }

    /** The criteria the screen gets when the server answers with [body]. */
    private suspend fun criteria(body: String): List<ReviewCriterion> {
        server.enqueue(answer(200, body))
        var shown: Review? = null
        repository().load(TASK) { review, _ ->
            shown = review
            true
        }
        return requireNotNull(shown).criterionLines
    }

    @Test
    fun `a load keeps when the review was asked for and how large it is`() = runTest {
        server.enqueue(answer(200, fixture("getMyReview")))
        var shown: Review? = null

        repository().load(TASK) { review, _ ->
            shown = review
            true
        }

        val review = requireNotNull(shown)
        assertEquals(OffsetDateTime.parse("2026-11-18T09:30:00Z"), review.reviewRequestedAt)
        assertEquals(ReviewSize(files = 3, filesUnknown = false, changedLines = 188), review.size)
    }

    @Test
    fun `a review the screen showed is kept with its fetch time`() = runTest {
        server.enqueue(answer(200, fixture("getMyReview")))

        repository().load(TASK) { _, _ -> true }

        val kept = requireNotNull(repository().cached(TASK))
        assertEquals("W101", kept.review.identifier)
        assertEquals(NOW, kept.fetchedAt)
    }

    @Test
    fun `a review the screen did not show is not kept`() = runTest {
        server.enqueue(answer(200, fixture("getMyReview")))

        repository().load(TASK) { _, _ -> false }

        assertNull(repository().cached(TASK))
    }

    @Test
    fun `a 404 forgets the cached review and its files`() = runTest {
        val file = keepReviewAndFile()
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        val result = repository().load(TASK) { _, _ -> error("a 404 shows nothing") }

        assertEquals(ReviewLoad.Gone, result)
        assertNull(repository().cached(TASK))
        assertNull(cache.cached(file))
    }

    @Test
    fun `a 403 is refused and keeps the cached review`() = runTest {
        keepReviewAndFile()
        server.enqueue(answer(403, """{"error":"forbidden"}"""))

        assertEquals(ReviewLoad.Failed(DecisionError.REFUSED), repository().load(TASK) { _, _ -> true })
        assertNotNull(repository().cached(TASK))
    }

    @Test
    fun `a 400 is refused`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(ReviewLoad.Failed(DecisionError.REFUSED), repository().load(TASK) { _, _ -> true })
    }

    @Test
    fun `a 406 is refused`() = runTest {
        server.enqueue(answer(406, """{"error":"not_acceptable"}"""))

        assertEquals(ReviewLoad.Failed(DecisionError.REFUSED), repository().load(TASK) { _, _ -> true })
    }

    @Test
    fun `a 429 is refused`() = runTest {
        server.enqueue(answer(429, """{"error":"rate_limited"}"""))

        assertEquals(ReviewLoad.Failed(DecisionError.REFUSED), repository().load(TASK) { _, _ -> true })
    }

    @Test
    fun `a 426 is refused and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(ReviewLoad.Failed(DecisionError.REFUSED), repository().load(TASK) { _, _ -> true })
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a load whose sign-in cannot be refreshed shows nothing and keeps no copy`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))
        var shown = false
        val repository = repository()

        val load = repository.load(TASK) { _, _ ->
            shown = true
            true
        }

        assertEquals(ReviewLoad.Failed(DecisionError.UNREACHABLE), load)
        assertEquals(2, server.requestCount)
        assertEquals(false, shown)
        assertNull(repository.cached(TASK))
    }

    @Test
    fun `a 200 with no body is refused`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(ReviewLoad.Failed(DecisionError.REFUSED), repository().load(TASK) { _, _ -> true })
    }

    @Test
    fun `a body missing a required field is refused`() = runTest {
        server.enqueue(answer(200, """{"data":{"summary":null}}"""))

        assertEquals(ReviewLoad.Failed(DecisionError.REFUSED), repository().load(TASK) { _, _ -> true })
    }

    @Test
    fun `no server is unreachable and keeps the cached review`() = runTest {
        keepReviewAndFile()
        server.close()

        assertEquals(ReviewLoad.Failed(DecisionError.UNREACHABLE), repository().load(TASK) { _, _ -> true })
        assertNotNull(repository().cached(TASK))
    }

    @Test
    fun `an already decided 409 names who decided and when`() {
        val body = conflict("already_decided", "approved", "Sam Rivera", "2026-12-11T09:58:00Z")

        assertEquals(
            ReviewConflict.AlreadyDecided("Sam Rivera", ReviewOutcome.APPROVED, Instant.parse("2026-12-11T09:58:00Z")),
            ReviewConflict.fromBody(body)
        )
    }

    @Test
    fun `an already decided 409 with changes requested says so`() {
        val body = conflict("already_decided", "changes_requested", "Sam Rivera", null)

        assertEquals(
            ReviewConflict.AlreadyDecided("Sam Rivera", ReviewOutcome.CHANGES_REQUESTED, null),
            ReviewConflict.fromBody(body)
        )
    }

    @Test
    fun `an already decided 409 with a blank name names nobody`() {
        val body = conflict("already_decided", "rejected", " ", null)

        assertEquals(ReviewConflict.AlreadyDecided(null, ReviewOutcome.OTHER, null), ReviewConflict.fromBody(body))
    }

    @Test
    fun `a resubmitted 409 asks to reload`() {
        assertEquals(
            ReviewConflict.Resubmitted,
            ReviewConflict.fromBody(conflict("resubmitted", "pending", null, null))
        )
    }

    @Test
    fun `an edited 409 reads as resubmitted`() {
        assertEquals(ReviewConflict.Resubmitted, ReviewConflict.fromBody(conflict("edited", "pending", null, null)))
    }

    @Test
    fun `a 409 body that is not a review conflict is no conflict`() {
        assertNull(ReviewConflict.fromBody("""{"error":"conflict"}"""))
        assertNull(ReviewConflict.fromBody("not json"))
        assertNull(ReviewConflict.fromBody(null))
    }

    private fun repository(): ReviewRepository = ReviewRepository(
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

    /** Keeps the fixture's review and its first file, as an earlier visit would have. */
    private suspend fun keepReviewAndFile(): CacheKey<*> {
        val review = fixtures.getMyReview(TASK)
        val version = requireNotNull(review.`data`.filesVersion)
        val file = CacheKey.reviewFile(TASK, 0, version)
        val epoch = cache.epoch()
        cache.store(review, CacheKey.review(TASK), epoch)
        cache.store(fixtures.getMyReviewFile(TASK, 0, version), file, epoch)
        return file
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

        /** How the shared fixture writes a met criterion. */
        const val MET = """"status": "met""""
        val NOW: Instant = Instant.parse("2026-12-11T10:00:00Z")
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(operationId: String): String =
            checkNotNull(ReviewRepositoryTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }

        fun conflict(error: String, status: String?, by: String?, at: String?): String {
            fun json(value: String?): String = value?.let { "\"$it\"" } ?: "null"
            return """{"error":"$error","message":"Changed.","review":{"task_id":$TASK,"identifier":"W101",""" +
                """"review_status":${json(status)},"review_requested_at":null,"reviewed_at":${json(at)},""" +
                """"reviewed_by":${json(by)}}}"""
        }
    }
}
