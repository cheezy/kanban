package com.stridelikeaboss.core.data

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.ApiClient
import com.stridelikeaboss.core.network.AppUpdateState
import com.stridelikeaboss.core.network.AppVersion
import java.time.Clock
import java.time.Instant
import java.time.ZoneOffset
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Each answer the real client can give New task's save and boards, and what the capture makes of it. */
@RunWith(AndroidJUnit4::class)
class CaptureRepositoryTest {
    @get:Rule
    internal val rule = CacheRule()

    private val server = MockWebServer()
    private val update = AppUpdateState { url -> "link:$url" }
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
    fun `a 201 is saved`() = runTest {
        server.enqueue(answer(201, fixture("captureMyTask")))

        assertEquals(CaptureResult.Saved, save())
    }

    @Test
    fun `a save posts the board, the kind and the title as typed`() = runTest {
        server.enqueue(answer(201, fixture("captureMyTask")))

        save(kind = CaptureKind.DEFECT, title = "  Fix the  login ", description = "Steps\n1. Open")
        val request = server.takeRequest()
        assertEquals("POST", request.method)
        assertEquals("/api/me/tasks", request.url.encodedPath)
        assertEquals(
            """{"board_id":12,"type":"defect","title":"  Fix the  login ","description":"Steps\n1. Open"}""",
            request.body?.utf8()
        )
    }

    @Test
    fun `a blank description is sent as null`() = runTest {
        server.enqueue(answer(201, fixture("captureMyTask")))

        save(kind = CaptureKind.WORK, description = " \n ")
        assertEquals(
            """{"board_id":12,"type":"work","title":"Add search","description":null}""",
            server.takeRequest().body?.utf8()
        )
    }

    @Test
    fun `a 403 for the plan asks for the plan`() = runTest {
        server.enqueue(answer(403, """{"error":"plan_required","message":"Upgrade"}"""))

        assertEquals(CaptureResult.PlanRequired, save())
    }

    @Test
    fun `any other 403 is forbidden`() = runTest {
        server.enqueue(answer(403, """{"error":"Forbidden"}"""))

        assertEquals(CaptureResult.Forbidden, save())
    }

    @Test
    fun `a 403 whose body is not JSON is forbidden`() = runTest {
        server.enqueue(answer(403, "Forbidden"))

        assertEquals(CaptureResult.Forbidden, save())
    }

    @Test
    fun `a 404 says the board is gone`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        assertEquals(CaptureResult.BoardGone, save())
    }

    @Test
    fun `a 422 on the title gives its first message`() = runTest {
        server.enqueue(answer(422, """{"errors":{"title":["should be at most 255 character(s)","is bad"]}}"""))

        assertEquals(CaptureResult.TitleRefused("should be at most 255 character(s)"), save())
    }

    @Test
    fun `a 422 with no Backlog column says so`() = runTest {
        server.enqueue(answer(422, """{"error":"no_backlog_column","message":"No Backlog"}"""))

        assertEquals(CaptureResult.NoBacklog, save())
    }

    @Test
    fun `a 422 at the WIP limit says Backlog is full`() = runTest {
        server.enqueue(answer(422, """{"error":"wip_limit_reached","message":"Full"}"""))

        assertEquals(CaptureResult.BacklogFull, save())
    }

    @Test
    fun `a 422 on another field is a failure`() = runTest {
        server.enqueue(answer(422, """{"errors":{"description":["is invalid"]}}"""))

        assertEquals(CaptureResult.Failed, save())
    }

    @Test
    fun `a 422 whose body is not JSON is a failure`() = runTest {
        server.enqueue(answer(422, "Unprocessable"))

        assertEquals(CaptureResult.Failed, save())
    }

    @Test
    fun `any other 4xx is a failure`() = runTest {
        server.enqueue(answer(400, """{"error":"bad_request"}"""))

        assertEquals(CaptureResult.Failed, save())
    }

    @Test
    fun `a 500 is a failure`() = runTest {
        server.enqueue(answer(500, """{"error":"Internal server error"}"""))

        assertEquals(CaptureResult.Failed, save())
    }

    @Test
    fun `a save answered with no body is a failure`() = runTest {
        server.enqueue(answer(201, ""))

        assertEquals(CaptureResult.Failed, save())
    }

    @Test
    fun `a save answered 426 is a failure and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(CaptureResult.Failed, save())
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `a save whose sign-in cannot be refreshed is a failure`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertEquals(CaptureResult.Failed, save())
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `a save remembers its board`() = runTest {
        server.enqueue(answer(201, fixture("captureMyTask")))

        save(boardId = 31)
        assertEquals(31, repository().lastBoard())
    }

    @Test
    fun `a refused save remembers nothing`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        save(boardId = 31)
        assertNull(repository().lastBoard())
    }

    @Test
    fun `a wipe forgets the last board`() = runTest {
        server.enqueue(answer(201, fixture("captureMyTask")))

        save(boardId = 31)
        cache.wipe()
        assertNull(repository().lastBoard())
    }

    @Test
    fun `a save answered after a wipe remembers nothing`() = runTest {
        val repository = repository()
        server.enqueue(
            MockResponse.Builder()
                .code(201)
                .addHeader("Content-Type", "application/json")
                .body(fixture("captureMyTask"))
                .headersDelay(LATE_MILLIS, TimeUnit.MILLISECONDS)
                .build()
        )
        val saving = async(io) { repository.save(31, CaptureKind.WORK, "Add search", "") }
        server.takeRequest()
        cache.wipe()

        assertEquals(CaptureResult.Saved, saving.await())
        assertNull(repository.lastBoard())
    }

    @Test
    fun `boards leaves out the read-only ones`() = runTest {
        server.enqueue(answer(200, BOARDS))

        assertEquals(listOf(12, 14), (repository().boards() as CaptureLoad.Loaded).boards.map(Board::id))
    }

    @Test
    fun `boards keeps the device's copy when the server fails`() = runTest {
        server.enqueue(answer(200, BOARDS))
        repository().boards()
        server.enqueue(answer(500, """{"error":"Internal server error"}"""))

        assertEquals(listOf(12, 14), (repository().boards() as CaptureLoad.Kept).boards.map(Board::id))
    }

    @Test
    fun `boards with no answer and no copy failed`() = runTest {
        server.enqueue(answer(500, """{"error":"Internal server error"}"""))

        assertEquals(CaptureLoad.Failed, repository().boards())
    }

    @Test
    fun `boards whose sign-in cannot be refreshed failed`() = runTest {
        server.enqueue(answer(401, """{"error":"unauthorized"}"""))
        server.enqueue(answer(400, """{"error":"invalid_grant"}"""))

        assertEquals(CaptureLoad.Failed, repository().boards())
        assertEquals(2, server.requestCount)
    }

    @Test
    fun `boards answered 403 failed`() = runTest {
        server.enqueue(answer(403, """{"error":"Forbidden"}"""))

        assertEquals(CaptureLoad.Failed, repository().boards())
    }

    @Test
    fun `boards answered 404 failed`() = runTest {
        server.enqueue(answer(404, """{"error":"Not found"}"""))

        assertEquals(CaptureLoad.Failed, repository().boards())
    }

    @Test
    fun `boards answered 426 failed and asks for the update`() = runTest {
        server.enqueue(answer(426, UPDATE_REQUIRED))

        assertEquals(CaptureLoad.Failed, repository().boards())
        assertEquals("link:$STORE_URL", update.required.value?.storeLink)
    }

    @Test
    fun `boards answered with no body failed`() = runTest {
        server.enqueue(answer(200, ""))

        assertEquals(CaptureLoad.Failed, repository().boards())
    }

    @Test
    fun `a save answered 409 is a failure`() = runTest {
        server.enqueue(answer(409, """{"error":"conflict"}"""))

        assertEquals(CaptureResult.Failed, save())
    }

    private suspend fun save(
        boardId: Int = BOARD,
        kind: CaptureKind = CaptureKind.WORK,
        title: String = "Add search",
        description: String = ""
    ): CaptureResult = repository().save(boardId, kind, title, description)

    private fun repository(): CaptureRepository = CaptureRepository(
        api = ApiClient.create(
            baseUrl = server.url("/").toString(),
            version = AppVersion.of("1.2.3", 42),
            tokens = StoredTokens,
            update = update,
            cleanups = emptySet(),
            io = io
        ),
        cache = cache,
        network = flowOf(true),
        clock = Clock.fixed(NOW, ZoneOffset.UTC)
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
        const val BOARD = 12
        const val LATE_MILLIS = 300L
        val NOW: Instant = Instant.parse("2026-12-17T10:00:00Z")
        const val STORE_URL = "https://play.google.com/store/apps/details?id=com.stridelikeaboss.app"
        const val UPDATE_REQUIRED = """{"error":"app_update_required","min_version":"9.0.0","store_url":"$STORE_URL"}"""
        const val COUNTS = """{"backlog":0,"ready":0,"doing":0,"review":0,"done":0}"""
        const val REST = """"workspace":null,"counts":$COUNTS,"idle_agents":0}"""
        const val BOARDS = """{"data":[""" +
            """{"id":12,"name":"Mine","access":"owner","group":"personal",$REST,""" +
            """{"id":13,"name":"Theirs","access":"read_only","group":"shared",$REST,""" +
            """{"id":14,"name":"Ours","access":"modify","group":"shared",$REST""" +
            """]}"""

        fun answer(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        fun fixture(operationId: String): String =
            checkNotNull(CaptureRepositoryTest::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }
    }
}
