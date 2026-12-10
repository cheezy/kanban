package com.stridelikeaboss.app.signin

import com.stridelikeaboss.core.auth.ApprovalKey
import com.stridelikeaboss.core.auth.ApprovalKeyMaker
import com.stridelikeaboss.core.auth.ApprovalUnlock
import com.stridelikeaboss.core.auth.AuthorizationGrant
import com.stridelikeaboss.core.auth.DeviceSecurity
import com.stridelikeaboss.core.auth.SignInError
import com.stridelikeaboss.core.auth.SignInException
import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.TokenExchange
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.auth.TokenStoreException
import com.stridelikeaboss.core.network.AppAccess
import com.stridelikeaboss.core.network.AppAccessSource
import java.io.IOException
import java.net.URI
import java.net.URLDecoder
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withContext
import kotlinx.coroutines.yield

/** Makes one fixed key once [gate] opens, or fails with [failure]. */
internal class FakeKeys(private val failure: SignInError? = null, private val gate: CompletableDeferred<Unit>? = null) :
    ApprovalKeyMaker {
    var asks = 0

    override suspend fun makeKey(): ApprovalKey {
        asks += 1
        gate?.await()
        failure?.let { throw SignInException(it) }
        return ApprovalKey(PUBLIC_KEY)
    }

    companion object {
        const val PUBLIC_KEY = "the-approval-public-key"
    }
}

/** Keeps every grant, and once [gate] opens answers with [PAIR] or fails with [failure]. */
internal class FakeExchange(var failure: SignInError? = null, private val gate: CompletableDeferred<Unit>? = null) :
    TokenExchange {
    val grants = mutableListOf<AuthorizationGrant>()

    override suspend fun exchange(grant: AuthorizationGrant): TokenPair {
        grants += grant
        gate?.await()
        failure?.let { throw SignInException(it) }
        return PAIR
    }

    companion object {
        val PAIR = TokenPair(accessToken = "access", refreshToken = "refresh")
    }
}

/**
 * A token store in memory. Its first [readFailures] reads fail as a Keystore
 * refusal does, [loseReads] fails whoever watches it, and with
 * [failsAfterSaving] a save keeps the pair and then fails, as a write whose
 * answer was lost does.
 */
internal class FakeStore(
    signedIn: Boolean = false,
    var readFailures: Int = 0,
    private val failsAfterSaving: Boolean = false
) : SignInStore {
    val saved = mutableListOf<TokenPair>()
    private var holdsPair = signedIn

    /** What a watcher is told: whether a pair is stored, or null once the store cannot be read. */
    private val told = MutableStateFlow<Boolean?>(signedIn)

    /** How many times the store was read from its start. */
    var watches = 0

    override val signedIn: Flow<Boolean> = flow {
        watches += 1
        if (readFailures > 0) {
            readFailures -= 1
            throw refusal()
        }
        told.value = holdsPair
        emitAll(told.map { it ?: throw refusal() })
    }

    override suspend fun save(pair: TokenPair) {
        saved += pair
        store(true)
        if (failsAfterSaving) {
            // Whoever watches the store sees the pair before the save fails, as with a real store.
            yield()
            throw TokenStoreException(IOException("the answer was lost"))
        }
    }

    /** The pair went: a refused refresh, or a sign-out. */
    fun signOut() {
        store(false)
    }

    /** The store can no longer be read: whoever watches it stops, until it is read from its start again. */
    fun loseReads() {
        told.value = null
    }

    private fun store(pair: Boolean) {
        holdsPair = pair
        told.value = pair
    }

    private fun refusal() = TokenStoreException(IOException("the Keystore refused"))
}

/** Answers [answer] once [gate] opens; with [ignoresCancel] it answers even a caller that left. */
internal class FakeAccess(
    var answer: AppAccess = AppAccess.UNLOCKED,
    var gate: CompletableDeferred<Unit>? = null,
    private val ignoresCancel: Boolean = false
) : AppAccessSource {
    var asks = 0

    override suspend fun load(): AppAccess {
        asks += 1
        if (ignoresCancel) withContext(NonCancellable) { gate?.await() } else gate?.await()
        return answer
    }
}

internal class FakeSecurity(var unlock: ApprovalUnlock = ApprovalUnlock.DEVICE_CREDENTIAL) : DeviceSecurity {
    override fun hasScreenLock(): Boolean = true

    override fun approvalUnlock(): ApprovalUnlock = unlock
}

/** An authorize page's URL, read as the web reads it. */
internal class AuthorizeUrl(url: String) {
    private val items: Map<String, String> = URI(url).rawQuery.split("&").associate { item ->
        val (name, value) = item.split("=", limit = 2)
        name to URLDecoder.decode(value, Charsets.UTF_8)
    }

    val redirect: String = items.getValue("redirect_uri")
    val state: String = items.getValue("state")

    /** The callback the web sends when the person allows the device. */
    fun allowed(): String = "$redirect?code=the-code&state=$state"

    /** The callback the web sends when the person presses Cancel. */
    fun denied(): String = "$redirect?error=access_denied&state=$state"

    /** A callback some other app made up. */
    fun forged(): String = "$redirect?code=stolen&state=another"
}
