package com.stridelikeaboss.core.auth

import java.io.IOException
import java.net.URI
import java.net.URLDecoder
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/** Makes one fixed key, or fails with [failure]; [events] hears when it is asked. */
internal class FakeKeyMaker(private val events: MutableList<String>, private val failure: SignInError? = null) :
    ApprovalKeyMaker {
    override suspend fun makeKey(): ApprovalKey {
        events += "key"
        failure?.let { throw SignInException(it) }
        return ApprovalKey(PUBLIC_KEY)
    }

    companion object {
        const val PUBLIC_KEY = "the-approval-public-key"
    }
}

/** Keeps every grant it is given, and answers with [PAIR] or fails with [failure]. */
internal class RecordingExchange(private val events: MutableList<String>, private val failure: SignInError? = null) :
    TokenExchange {
    val grants = mutableListOf<AuthorizationGrant>()

    override suspend fun exchange(grant: AuthorizationGrant): TokenPair {
        events += "exchange"
        grants += grant
        failure?.let { throw SignInException(it) }
        return PAIR
    }

    companion object {
        val PAIR = TokenPair(accessToken = "access", refreshToken = "refresh")
    }
}

/** A store in memory; with [refusesSave] every save fails as the Keystore's refusal does. */
internal class MemoryStore(private val refusesSave: Boolean = false) : SignInStore {
    val saved = mutableListOf<TokenPair>()
    private val isSignedIn = MutableStateFlow(false)

    override val signedIn: Flow<Boolean> = isSignedIn

    override suspend fun save(pair: TokenPair) {
        if (refusesSave) throw TokenStoreException(IOException("the Keystore refused"))
        saved += pair
        isSignedIn.value = true
    }
}

/** An authorize page's URL, read as the web reads it. */
internal class AuthorizePage(url: String) {
    private val items: Map<String, String> = URI(url).rawQuery.split("&").associate { item ->
        val (name, value) = item.split("=", limit = 2)
        name to URLDecoder.decode(value, Charsets.UTF_8)
    }

    val redirect: String = items.getValue("redirect_uri")
    val state: String = items.getValue("state")
    val challenge: String = items.getValue("code_challenge")
    val deviceName: String = items.getValue("device_name")

    /** The callback the web sends when the person allows the device. */
    fun allowed(code: String = "the-code"): String = "$redirect?code=$code&state=$state"

    /** The callback the web sends when the person presses Cancel. */
    fun denied(): String = "$redirect?error=access_denied&state=$state"
}
