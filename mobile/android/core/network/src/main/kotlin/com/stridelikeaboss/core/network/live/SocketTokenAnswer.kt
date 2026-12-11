package com.stridelikeaboss.core.network.live

import com.stridelikeaboss.core.network.SessionException
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.generated.infrastructure.ClientException
import com.stridelikeaboss.core.network.generated.infrastructure.ServerException
import java.io.IOException
import java.time.format.DateTimeParseException
import kotlinx.serialization.SerializationException

/** What `POST /api/me/socket_token` answered, sorted by what [LiveChannel] does next. */
internal sealed interface SocketTokenAnswer {
    /** A token for one connect; [toString] never prints it. */
    class Token(val value: String) : SocketTokenAnswer {
        override fun toString(): String = "Token(redacted)"
    }

    /**
     * The refresh was refused, so the device is signed out: the client has
     * already cleared the tokens and run every sign-out cleanup.
     */
    data object SignedOut : SocketTokenAnswer

    /** The plan does not include the app (403), or this version is too old (426). */
    data object Unavailable : SocketTokenAnswer

    /**
     * Anything else, which a later try can fix: no network, a server error, a
     * token store that refused for now, or an answer that did not decode. A
     * 401 left after a good refresh is one too: the next try's refresh is
     * refused if the device was revoked, and that signs out.
     */
    data object Failed : SocketTokenAnswer

    companion object {
        /** Asks [api] for a socket token; a cancellation passes through. */
        suspend fun from(api: StrideApi): SocketTokenAnswer = try {
            Token(api.createMySocketToken().data.token)
        } catch (_: SessionException.SignedOut) {
            SignedOut
        } catch (_: IOException) {
            Failed
        } catch (refused: ClientException) {
            if (refused.statusCode in UNAVAILABLE) Unavailable else Failed
        } catch (_: ServerException) {
            Failed
        } catch (_: UnsupportedOperationException) {
            Failed
        } catch (_: SerializationException) {
            Failed
        } catch (_: DateTimeParseException) {
            Failed
        }

        private val UNAVAILABLE = setOf(403, 426)
    }
}
