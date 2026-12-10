package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.generated.infrastructure.ClientException
import com.stridelikeaboss.core.network.generated.infrastructure.ServerException
import java.io.IOException
import java.time.format.DateTimeParseException
import kotlinx.serialization.SerializationException

/** Why a [StrideApi] call gave no answer the app can use. */
internal enum class ApiFailure {
    /** No answer came: offline, a timeout, or no usable token just now. */
    UNREACHABLE,

    /** The server answered with an error, or with a body the app cannot read. */
    REFUSED
}

/**
 * Runs [call] and sorts what a [StrideApi] call fails with: an `IOException`
 * is [ApiFailure.UNREACHABLE]; the generated client's errors for a 4xx or 5xx
 * answer, a redirect it does not follow, and a body that does not decode, a
 * 2xx answer with no body included, are [ApiFailure.REFUSED]. A cancellation
 * is none of these and passes through.
 */
internal inline fun <T> apiCall(call: () -> T, onFailure: (ApiFailure) -> T): T = try {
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
