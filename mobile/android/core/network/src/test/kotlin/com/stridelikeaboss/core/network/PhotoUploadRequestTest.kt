package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** What the real client writes for a photo, which the server reads from a part named `file`. */
class PhotoUploadRequestTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val server = MockWebServer()

    @Before
    fun start() {
        server.enqueue(
            MockResponse.Builder()
                .code(201)
                .addHeader("Content-Type", "application/json")
                .body(SharedFixtures.body("attachPhotoToMyTask"))
                .build()
        )
        server.start()
    }

    @After
    fun stop() {
        server.close()
    }

    @Test
    fun `a photo goes to its task's attachments as a form`() = runTest {
        api().attachPhotoToMyTask(TASK, photo())

        val request = server.takeRequest()
        assertEquals("POST /api/me/tasks/$TASK/attachments", "${request.method} ${request.url.encodedPath}")
        assertEquals("multipart/form-data", request.headers["Content-Type"]?.substringBefore(";"))
    }

    @Test
    fun `the file part has the photo's own name and bytes`() = runTest {
        api().attachPhotoToMyTask(TASK, photo())

        val body = body(server.takeRequest())
        assertTrue(body, """name="file"; filename="example.jpg"""" in body)
        assertTrue(body, "\r\n\r\n$BYTES\r\n--" in body)
    }

    @Test
    fun `a photo sent with a key carries it`() = runTest {
        api().attachPhotoToMyTask(TASK, photo(), idempotencyKey = "example-key")

        assertEquals("example-key", server.takeRequest().headers["Idempotency-Key"])
    }

    @Test
    fun `a photo sent without a key names none`() = runTest {
        api().attachPhotoToMyTask(TASK, photo())

        assertNull(server.takeRequest().headers["Idempotency-Key"])
    }

    @Test
    fun `the answer is the attachment the server stored`() = runTest {
        assertEquals("sync-button.jpg", api().attachPhotoToMyTask(TASK, photo()).`data`.filename)
    }

    private fun photo(): File = folder.newFile("example.jpg").apply { writeText(BYTES) }

    private fun body(request: RecordedRequest): String = request.body?.utf8().orEmpty()

    private fun api(): StrideApi = ApiClient.create(
        baseUrl = server.url("/").toString(),
        version = AppVersion.of("1.2.3", 42),
        tokens = FakeSessionTokens(),
        update = AppUpdateState { url -> "link:$url" },
        cleanups = emptySet(),
        io = Dispatchers.IO
    )

    private companion object {
        const val TASK = 4812
        const val BYTES = "example photo bytes"
    }
}
