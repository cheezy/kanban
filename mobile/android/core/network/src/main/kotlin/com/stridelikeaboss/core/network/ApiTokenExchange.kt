package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.auth.AuthorizationGrant
import com.stridelikeaboss.core.auth.DeviceClass
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.auth.SignInException
import com.stridelikeaboss.core.auth.TokenExchange
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.generated.models.OAuthTokenRequest

/**
 * The authorization-code grant at `/oauth/token`, through the app's one API
 * client. The server creates the device from this request, with the approval
 * public key later approvals are checked against, and refuses one without the
 * platform, the device class or the key. Its failures hold no part of the
 * request or the answer, which carry the code and the tokens.
 */
public class ApiTokenExchange(private val api: StrideApi) : TokenExchange {
    override suspend fun exchange(grant: AuthorizationGrant): TokenPair {
        // A redirect the contract does not list cannot be sent, so the code is not spent on it.
        val request = request(grant) ?: throw SignInException(SignInError.FAILED)
        val tokens = apiCall({ api.oauthToken(request) }) { failure ->
            throw SignInException(if (failure == ApiFailure.UNREACHABLE) SignInError.NETWORK else SignInError.FAILED)
        }
        return TokenPair(tokens.accessToken, tokens.refreshToken)
    }

    private fun request(grant: AuthorizationGrant): OAuthTokenRequest? {
        val redirect = SENDABLE_REDIRECTS.firstOrNull { it.value == grant.redirectUri } ?: return null
        val device = grant.device
        return OAuthTokenRequest(
            grantType = OAuthTokenRequest.GrantType.authorization_code,
            clientId = OAuthTokenRequest.ClientId.stride_android,
            code = grant.code,
            codeVerifier = grant.codeVerifier,
            redirectUri = redirect,
            platform = OAuthTokenRequest.Platform.android,
            deviceClass = when (device.deviceClass) {
                DeviceClass.PHONE -> OAuthTokenRequest.DeviceClass.phone
                DeviceClass.TABLET -> OAuthTokenRequest.DeviceClass.tablet
            },
            model = device.model,
            osVersion = device.osVersion,
            appVersion = device.appVersion,
            locale = device.locale,
            timeZone = device.timeZone,
            approvalPublicKey = grant.approvalPublicKey
        )
    }

    private companion object {
        val SENDABLE_REDIRECTS =
            OAuthTokenRequest.RedirectUri.entries - OAuthTokenRequest.RedirectUri.unknown_default_open_api
    }
}
