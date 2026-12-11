package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.generated.infrastructure.ClientError
import com.stridelikeaboss.core.network.generated.infrastructure.ClientException
import com.stridelikeaboss.core.network.generated.infrastructure.ServerException
import java.io.IOException
import java.time.format.DateTimeParseException
import kotlinx.serialization.SerializationException

/** Why a [StrideApi] call gave no answer the app can use. */
public enum class ApiFailure {
    /** No answer came: offline, a timeout, or no usable token just now. */
    UNREACHABLE,

    /** The server answered with an error, or with a body the app cannot read. */
    REFUSED
}

/** A 4xx answer: its status, and its body when the body is text. */
public class ApiRefusal @PublishedApi internal constructor(public val status: Int, public val body: String?)

/**
 * Runs [call] as [apiCall] does, but hands a 4xx answer to [onRefusal] with
 * its status and body, for a caller whose answer depends on why it was refused.
 */
public inline fun <T> apiCall(call: () -> T, onRefusal: (ApiRefusal) -> T, onFailure: (ApiFailure) -> T): T = apiCall({
    try {
        call()
    } catch (refused: ClientException) {
        onRefusal(ApiRefusal(refused.statusCode, (refused.response as? ClientError<*>)?.body as? String))
    }
}, onFailure)

/**
 * Runs [call] and sorts what a [StrideApi] call fails with: an `IOException`
 * is [ApiFailure.UNREACHABLE]; the generated client's errors for a 4xx or 5xx
 * answer, a redirect it does not follow, and a body that does not decode, a
 * 2xx answer with no body included, are [ApiFailure.REFUSED]. A cancellation
 * is none of these and passes through.
 */
public inline fun <T> apiCall(call: () -> T, onFailure: (ApiFailure) -> T): T = try {
    call()
} catch (_: IOException) {
    onFailure(ApiFailure.UNREACHABLE)
} catch (_: ClientException) {
    onFailure(ApiFailure.REFUSED)
} catch (_: ServerException) {
    onFailure(ApiFailure.REFUSED)
} catch (_: UnsupportedOperationException) {
    onFailure(ApiFailure.REFUSED)
} catch (_: SerializationException) {
    onFailure(ApiFailure.REFUSED)
} catch (_: DateTimeParseException) {
    onFailure(ApiFailure.REFUSED)
}
