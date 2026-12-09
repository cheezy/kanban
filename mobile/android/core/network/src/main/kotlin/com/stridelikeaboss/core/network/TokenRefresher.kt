package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.generated.apis.OAuthApi
import com.stridelikeaboss.core.network.generated.infrastructure.ApiResponse
import com.stridelikeaboss.core.network.generated.infrastructure.ClientError
import com.stridelikeaboss.core.network.generated.infrastructure.Success
import com.stridelikeaboss.core.network.generated.models.OAuthTokenResponse
import java.io.IOException
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Call

/** What the server said to a refresh token. */
internal sealed interface RefreshOutcome {
    data class Refreshed(val pair: TokenPair) : RefreshOutcome

    /** `invalid_grant`: the sign-in is over, used twice, expired or revoked. */
    data object Refused : RefreshOutcome

    /** No answer the app can use; the sign-in stays. */
    data object Unavailable : RefreshOutcome
}

internal fun interface TokenRefresher {
    /** Sends [refreshToken] once; never repeats it, since the server revokes a reused one. */
    fun refresh(refreshToken: String): RefreshOutcome
}

/**
 * Sends the refresh token to `/oauth/token` in the form body, with no
 * `Authorization` header, through [client]: the client with the version
 * header and the 426 check but without the token refresh, so a refresh never
 * starts another.
 */
internal class OAuthTokenRefresher(baseUrl: String, client: Call.Factory) : TokenRefresher {
    private val oauth = OAuthApi(baseUrl, client)

    override fun refresh(refreshToken: String): RefreshOutcome = try {
        outcome(send(refreshToken))
    } catch (e: IOException) {
        RefreshOutcome.Unavailable
    } catch (e: SerializationException) {
        RefreshOutcome.Unavailable
    }

    private fun send(refreshToken: String): ApiResponse<OAuthTokenResponse?> = oauth.oauthTokenWithHttpInfo(
        grantType = OAuthApi.GrantTypeOauthToken.refresh_token,
        clientId = OAuthApi.ClientIdOauthToken.stride_android,
        code = null,
        codeVerifier = null,
        redirectUri = null,
        refreshToken = refreshToken,
        platform = null,
        deviceClass = null,
        model = null,
        osVersion = null,
        appVersion = null,
        locale = null,
        timeZone = null,
        approvalPublicKey = null
    )

    private fun outcome(response: ApiResponse<OAuthTokenResponse?>): RefreshOutcome = when {
        response is Success -> response.data?.let {
            RefreshOutcome.Refreshed(TokenPair(it.accessToken, it.refreshToken))
        }
            ?: RefreshOutcome.Unavailable

        response is ClientError && response.statusCode == BAD_REQUEST && invalidGrant(response.body) ->
            RefreshOutcome.Refused

        else -> RefreshOutcome.Unavailable
    }

    /** Reads only the `error` code, so an answer missing its description still counts. */
    private fun invalidGrant(body: Any?): Boolean {
        val text = body as? String ?: return false
        val error = try {
            (Json.parseToJsonElement(text) as? JsonObject)?.get("error") as? JsonPrimitive
        } catch (e: SerializationException) {
            null
        }
        return error?.content == INVALID_GRANT
    }

    private companion object {
        const val BAD_REQUEST = 400
        const val INVALID_GRANT = "invalid_grant"
    }
}
