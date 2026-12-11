package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.generated.infrastructure.ClientError
import com.stridelikeaboss.core.network.generated.infrastructure.ClientException
import com.stridelikeaboss.core.network.generated.infrastructure.ServerException
import java.io.IOException
import java.time.format.DateTimeParseException
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.SerializationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/** One test for each thing a [StrideApi] call fails with, and what [apiCall] makes of it. */
class ApiFailureTest {
    private fun sorted(thrown: Throwable): ApiFailure? {
        var failure: ApiFailure? = null
        apiCall<Unit>({ throw thrown }) { failure = it }
        return failure
    }

    @Test
    fun `an answer is passed on`() {
        assertEquals("the answer", apiCall({ "the answer" }) { "a failure" })
    }

    @Test
    fun `a transport failure is unreachable`() {
        assertEquals(ApiFailure.UNREACHABLE, sorted(IOException("no route")))
    }

    @Test
    fun `a session with no usable token is unreachable`() {
        assertEquals(ApiFailure.UNREACHABLE, sorted(SessionException.SignedOut()))
    }

    @Test
    fun `a 4xx answer is refused`() {
        assertEquals(ApiFailure.REFUSED, sorted(ClientException("Client error", 400)))
    }

    @Test
    fun `a 5xx answer is refused`() {
        assertEquals(ApiFailure.REFUSED, sorted(ServerException("Server error", 503)))
    }

    @Test
    fun `a redirect the client does not follow is refused`() {
        assertEquals(ApiFailure.REFUSED, sorted(UnsupportedOperationException("a redirect")))
    }

    @Test
    fun `a body missing a field is refused`() {
        assertEquals(ApiFailure.REFUSED, sorted(SerializationException("no access_token")))
    }

    @Test
    fun `a date with no offset is refused`() {
        assertEquals(ApiFailure.REFUSED, sorted(DateTimeParseException("no offset", "2026-12-09T10:00:00", 19)))
    }

    @Test
    fun `a 4xx answer is handed over with its status and text body`() {
        val response = ClientError<Unit>(body = """{"error":"not_movable"}""", statusCode = 422)

        val refusal = apiCall<ApiRefusal?>({ throw ClientException("Client error", 422, response) }, { it }) { null }

        assertEquals(422, refusal?.status)
        assertEquals("""{"error":"not_movable"}""", refusal?.body)
    }

    @Test
    fun `a 4xx answer whose body is not text is handed over without one`() {
        val response = ClientError<Unit>(body = 42, statusCode = 409)

        val refusal = apiCall<ApiRefusal?>({ throw ClientException("Client error", 409, response) }, { it }) { null }

        assertEquals(409, refusal?.status)
        assertNull(refusal?.body)
    }

    @Test
    fun `a failure that is no 4xx answer is still sorted`() {
        val failure = apiCall<ApiFailure?>({ throw ServerException("Server error", 503) }, { null }) { it }

        assertEquals(ApiFailure.REFUSED, failure)
    }

    @Test
    fun `a cancellation passes through`() {
        val cancelled = CancellationException("the caller left")

        val thrown = try {
            sorted(cancelled)
            null
        } catch (e: CancellationException) {
            e
        }

        assertSame(cancelled, thrown)
    }
}
