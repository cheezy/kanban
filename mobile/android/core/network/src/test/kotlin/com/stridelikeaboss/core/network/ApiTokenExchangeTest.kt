package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.auth.AuthorizationGrant
import com.stridelikeaboss.core.auth.DeviceClass
import com.stridelikeaboss.core.auth.DeviceDetails
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.auth.SignInException
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.infrastructure.ClientException
import com.stridelikeaboss.core.network.generated.models.OAuthTokenRequest
import com.stridelikeaboss.core.network.generated.models.OAuthTokenRequest.RedirectUri
import com.stridelikeaboss.core.network.generated.models.OAuthTokenResponse
import java.io.IOException
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.SerializationException
import org.junit.Assert.assertEquals
import org.junit.Test

class ApiTokenExchangeTest {
    /** The fixture server, keeping each token request and failing it with [failure] when there is one. */
    private class TokenApi(
        private val failure: Exception? = null,
        private val fixtures: StrideApi = FixtureStrideApi()
    ) : StrideApi by fixtures {
        val requests = mutableListOf<OAuthTokenRequest>()

        override suspend fun oauthToken(request: OAuthTokenRequest): OAuthTokenResponse {
            requests += request
            failure?.let { throw it }
            return fixtures.oauthToken(request)
        }
    }

    private val tablet = DeviceDetails.of(
        name = "Ada's tablet",
        deviceClass = DeviceClass.TABLET,
        model = "Pixel Tablet",
        osVersion = "17",
        appVersion = "0.1.0",
        locale = "fr-CA",
        timeZone = "Europe/Paris"
    )

    private fun grant(redirect: String = HTTPS_REDIRECT, device: DeviceDetails = tablet) = AuthorizationGrant(
        code = "the-code",
        codeVerifier = "the-verifier",
        redirectUri = redirect,
        device = device,
        approvalPublicKey = "the-public-key"
    )

    private suspend fun error(api: StrideApi, grant: AuthorizationGrant = grant()): SignInError =
        failure<SignInException> { ApiTokenExchange(api).exchange(grant) }.error

    @Test
    fun `the exchange sends the code, the verifier, the redirect, the device and the approval public key`() = runTest {
        val api = TokenApi()

        ApiTokenExchange(api).exchange(grant())

        assertEquals(
            OAuthTokenRequest(
                grantType = OAuthTokenRequest.GrantType.authorization_code,
                clientId = OAuthTokenRequest.ClientId.stride_android,
                code = "the-code",
                codeVerifier = "the-verifier",
                redirectUri = HTTPS,
                platform = OAuthTokenRequest.Platform.android,
                deviceClass = OAuthTokenRequest.DeviceClass.tablet,
                model = "Pixel Tablet",
                osVersion = "17",
                appVersion = "0.1.0",
                locale = "fr-CA",
                timeZone = "Europe/Paris",
                approvalPublicKey = "the-public-key"
            ),
            api.requests.single()
        )
    }

    @Test
    fun `the answer is the device's token pair`() = runTest {
        val pair = ApiTokenExchange(TokenApi()).exchange(grant())

        assertEquals(
            TokenPair("EXAMPLE-access-token-for-previews-only", "EXAMPLE-refresh-token-for-previews-only"),
            pair
        )
    }

    @Test
    fun `a phone on a local server sends the private scheme and the phone class`() = runTest {
        val api = TokenApi()
        val phone = DeviceDetails.of(name = "Pixel 7", deviceClass = DeviceClass.PHONE)

        ApiTokenExchange(api).exchange(grant(redirect = SCHEME_REDIRECT, device = phone))

        val request = api.requests.single()
        assertEquals(SCHEME_REDIRECT, request.redirectUri?.value)
        assertEquals(OAuthTokenRequest.DeviceClass.phone, request.deviceClass)
        assertEquals(
            listOf<String?>(null, null, null, null, null),
            with(request) { listOf(model, osVersion, appVersion, locale, timeZone) }
        )
    }

    @Test
    fun `a redirect the contract does not list fails unsent, so the code is not spent`() = runTest {
        val api = TokenApi()

        assertEquals(SignInError.FAILED, error(api, grant(redirect = "https://review.example/oauth/callback")))
        assertEquals(emptyList<OAuthTokenRequest>(), api.requests)
    }

    @Test
    fun `the generator's own unknown value is not a redirect to send`() = runTest {
        val api = TokenApi()

        assertEquals(SignInError.FAILED, error(api, grant(redirect = "unknown_default_open_api")))
        assertEquals(emptyList<OAuthTokenRequest>(), api.requests)
    }

    @Test
    fun `a server that cannot be reached is a network error`() = runTest {
        assertEquals(SignInError.NETWORK, error(TokenApi(IOException("no route"))))
    }

    @Test
    fun `the offline fixture server is a network error`() = runTest {
        assertEquals(SignInError.NETWORK, error(FixtureStrideApi(unreachable = setOf("oauthToken"))))
    }

    @Test
    fun `a refused code fails the sign-in and is sent once`() = runTest {
        val api = TokenApi(ClientException("Client error", 400))

        assertEquals(SignInError.FAILED, error(api))
        assertEquals(1, api.requests.size)
    }

    @Test
    fun `an answer the app cannot read fails the sign-in`() = runTest {
        assertEquals(SignInError.FAILED, error(TokenApi(SerializationException("no access_token"))))
    }

    private companion object {
        val HTTPS = RedirectUri.httpsColonSlashSlashWwwPeriodStridelikeabossPeriodComSlashOauthSlashCallback
        const val HTTPS_REDIRECT = "https://www.stridelikeaboss.com/oauth/callback"
        const val SCHEME_REDIRECT = "com.stridelikeaboss.app:/oauth/callback"
    }
}
