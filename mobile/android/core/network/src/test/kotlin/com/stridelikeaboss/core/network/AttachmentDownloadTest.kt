package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.infrastructure.ClientException
import com.stridelikeaboss.core.network.generated.infrastructure.ServerException
import java.io.File
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.SocketEffect
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

/** The one operation that answers with a file's own bytes. */
class AttachmentDownloadTest {
    private val server = MockWebServer()

    @Before
    fun start() {
        server.start()
    }

    @After
    fun stop() {
        server.close()
    }

    @Test
    fun `a download asks for the attachment under its task`() = runTest {
        server.enqueue(file(BYTES))

        api().getMyTaskAttachment(TASK, ATTACHMENT).delete()

        val request = server.takeRequest()
        assertEquals(
            "GET /api/me/tasks/$TASK/attachments/$ATTACHMENT",
            "${request.method} ${request.url.encodedPath}"
        )
    }

    @Test
    fun `the file holds exactly the bytes that were sent`() = runTest {
        server.enqueue(file(BYTES))

        assertArrayEquals(BYTES, read(api().getMyTaskAttachment(TASK, ATTACHMENT)))
    }

    @Test
    fun `a file that looks like JSON is kept as it is`() = runTest {
        server.enqueue(file("{\"data\": 1}\r\n".toByteArray(), type = "application/json"))

        assertEquals("{\"data\": 1}\r\n", String(read(api().getMyTaskAttachment(TASK, ATTACHMENT))))
    }

    @Test
    fun `a transfer that ends early fails instead of giving half a file`() = runTest {
        server.enqueue(
            file(BYTES).newBuilder()
                .setHeader("Content-Length", BYTES.size + 1L)
                .onResponseEnd(SocketEffect.CloseSocket())
                .build()
        )

        failure<IOException> { api().getMyTaskAttachment(TASK, ATTACHMENT) }
    }

    @Test
    fun `a file that is gone is refused with its status`() = runTest {
        server.enqueue(refusal(404, """{"error":"Not Found"}"""))

        assertEquals(404, failure<ClientException> { api().getMyTaskAttachment(TASK, ATTACHMENT) }.statusCode)
    }

    @Test
    fun `storage that stays down is refused with its status`() = runTest {
        repeat(2) { server.enqueue(refusal(503, """{"error":"storage_unavailable","message":"Try again."}""")) }

        assertEquals(503, failure<ServerException> { api().getMyTaskAttachment(TASK, ATTACHMENT) }.statusCode)
    }

    @Test
    fun `the fixtures answer a download with a PNG`() = runTest {
        val bytes = read(FixtureStrideApi().getMyTaskAttachment(TASK, ATTACHMENT))

        assertArrayEquals(PNG_SIGNATURE, bytes.copyOf(PNG_SIGNATURE.size))
    }

    @Test
    fun `an unreachable download of the fixtures fails as the network does`() = runTest {
        val api = FixtureStrideApi(unreachable = setOf("getMyTaskAttachment"))

        failure<IOException> { api.getMyTaskAttachment(TASK, ATTACHMENT) }
    }

    private fun file(bytes: ByteArray, type: String = "image/jpeg"): MockResponse = MockResponse.Builder()
        .body(Buffer().write(bytes))
        .addHeader("Content-Type", type)
        .addHeader("Content-Disposition", "attachment; filename=\"a b.jpg\"; filename*=UTF-8''a%20b.jpg")
        .build()

    private fun refusal(status: Int, body: String): MockResponse = MockResponse.Builder()
        .code(status)
        .addHeader("Content-Type", "application/json")
        .body(body)
        .build()

    private fun read(file: File): ByteArray = file.readBytes().also { file.delete() }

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
        const val ATTACHMENT = 731

        /** Every byte value, so none is changed or lost on the way through a string. */
        val BYTES = ByteArray(256) { it.toByte() }
        val PNG_SIGNATURE = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
    }
}
