package com.stridelikeaboss.core.network.live

import com.stridelikeaboss.core.network.SessionException
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.infrastructure.ClientException
import com.stridelikeaboss.core.network.generated.infrastructure.ServerException
import com.stridelikeaboss.core.network.generated.models.MeSocketTokenResponse
import java.io.IOException
import java.time.format.DateTimeParseException
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.SerializationException
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** Each way `POST /api/me/socket_token` can fail sorts as the answer that decides what [LiveChannel] does next. */
@RunWith(Parameterized::class)
internal class SocketTokenAnswerFailureTest(
    @Suppress("unused") private val name: String,
    private val failure: Exception,
    private val answer: SocketTokenAnswer
) {
    @Test
    fun `sorts the failure`() = runTest {
        assertEquals(answer, SocketTokenAnswer.from(FailingApi(failure)))
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun failures(): List<Array<Any>> = listOf(
            arrayOf("refused refresh", SessionException.SignedOut(), SocketTokenAnswer.SignedOut),
            arrayOf("no network", IOException("offline"), SocketTokenAnswer.Failed),
            arrayOf("token store for now", SessionException.TokenStoreUnavailable(), SocketTokenAnswer.Failed),
            arrayOf("refresh for now", SessionException.RefreshUnavailable(), SocketTokenAnswer.Failed),
            arrayOf("403 plan_required", ClientException("plan_required", 403), SocketTokenAnswer.Unavailable),
            arrayOf("426 update required", ClientException("update_required", 426), SocketTokenAnswer.Unavailable),
            arrayOf("401 after a good refresh", ClientException("unauthorized", 401), SocketTokenAnswer.Failed),
            arrayOf("429", ClientException("slow_down", 429), SocketTokenAnswer.Failed),
            arrayOf("503", ServerException("unavailable", 503), SocketTokenAnswer.Failed),
            arrayOf("unexpected status", UnsupportedOperationException("302"), SocketTokenAnswer.Failed),
            arrayOf("undecodable body", SerializationException("no token"), SocketTokenAnswer.Failed),
            arrayOf("date with no offset", DateTimeParseException("bad", "2026", 0), SocketTokenAnswer.Failed)
        )
    }
}

/** The fixture API with its socket-token request throwing [failure]. */
internal class FailingApi(private val failure: Exception, fixtures: StrideApi = FixtureStrideApi()) :
    StrideApi by fixtures {
    override suspend fun createMySocketToken(): MeSocketTokenResponse = throw failure
}
