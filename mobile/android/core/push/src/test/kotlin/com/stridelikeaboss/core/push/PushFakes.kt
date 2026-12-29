package com.stridelikeaboss.core.push

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import androidx.datastore.core.DataStore
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.SessionWriter
import com.stridelikeaboss.core.auth.SignInStore
import com.stridelikeaboss.core.auth.TokenPair
import java.io.IOException
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flowOf
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.RecordedRequest

/** Hands out [token], and counts what is asked of it. */
internal class FakePushTokens(@Volatile var token: String? = "example-token-one") : PushTokens {
    val asks = AtomicInteger()
    val deletes = AtomicInteger()

    /** Runs before the token is given, to stand for a slow Google Play services. */
    var beforeAnswer: suspend () -> Unit = {}

    /** What a deletion comes to: done at once, unless a test keeps the call or drops it as a failure. */
    var deletion: (done: () -> Unit) -> Unit = { done -> done() }

    override suspend fun current(): String? {
        asks.incrementAndGet()
        beforeAnswer()
        return token
    }

    override fun delete(done: () -> Unit) {
        deletes.incrementAndGet()
        gone = false
        deletion {
            gone = true
            done()
        }
    }

    @Volatile
    private var gone = true

    override suspend fun deleted(): Boolean = gone
}

internal class FakeNotificationAccess(override var asksPermission: Boolean = true, @Volatile var on: Boolean = true) :
    NotificationAccess {
    override fun enabled(): Boolean = on
}

/** A session that is signed in until [pair] is null. */
@OptIn(SessionWriter::class)
internal class FakeSession(@Volatile var pair: TokenPair? = TokenPair("example-access", "example-refresh")) :
    SessionTokens {
    override suspend fun read(): TokenPair? = pair

    override suspend fun rotate(previous: TokenPair, next: TokenPair): Boolean {
        pair = next
        return true
    }

    override suspend fun clear() {
        pair = null
    }
}

/** A session whose reads are [answer]'s: one that ends meanwhile, one that is slow or one that cannot be read. */
@OptIn(SessionWriter::class)
internal class SessionAnswering(private val answer: suspend () -> TokenPair?) : SessionTokens by FakeSession() {
    override suspend fun read(): TokenPair? = answer()
}

/** The app's tap intents, without the app: they name an activity here and hold the keys as its do. */
internal class FakeTaps(private val context: Context) : TapIntents {
    override fun intent(keys: RouteKeys): Intent = Intent().setClassName(context, ACTIVITY).apply {
        data = Uri.fromParts("example", keys.toString(), null)
        for ((name, value) in keys.toMap()) putExtra(name, value)
    }

    companion object {
        const val ACTIVITY = "com.example.OpenedActivity"
    }
}

/** This context in the locale [tag] names, as a phone set to it reads its strings. */
internal fun Context.inLocale(tag: String): Context = createConfigurationContext(
    Configuration(resources.configuration).apply { setLocale(Locale.forLanguageTag(tag)) }
)

/** The server's side of the device's endpoints: it keeps each request as "METHOD path body". */
internal class DeviceServer : Dispatcher() {
    val requests = CopyOnWriteArrayList<String>()

    /** How the push token's requests are answered; each test sets what it needs. */
    @Volatile
    var answer: (body: String) -> MockResponse = { ok() }

    /** When set, the first request waits for it, so a test can act while it is on its way. */
    @Volatile
    var firstWaits: CountDownLatch? = null
    val firstArrived = CountDownLatch(1)

    override fun dispatch(request: RecordedRequest): MockResponse {
        val body = request.body?.utf8().orEmpty()
        val first = requests.isEmpty()
        requests += "${request.method} ${request.url.encodedPath} $body".trim()
        if (first) {
            firstArrived.countDown()
            firstWaits?.await(WAIT_SECONDS, TimeUnit.SECONDS)
        }
        return when {
            request.url.encodedPath == "/oauth/token" -> status(400, """{"error":"invalid_grant"}""")
            request.method == "DELETE" -> MockResponse.Builder().code(204).build()
            else -> answer(body)
        }
    }

    companion object {
        const val WAIT_SECONDS = 5L

        fun ok(): MockResponse = status(200, fixture("updateCurrentDevice"))

        fun status(code: Int, body: String): MockResponse = MockResponse.Builder()
            .code(code)
            .addHeader("Content-Type", "application/json")
            .body(body)
            .build()

        private fun fixture(operationId: String): String =
            checkNotNull(DeviceServer::class.java.getResourceAsStream("/$operationId.json")) {
                "No shared fixture is named $operationId.json"
            }.use { stream -> stream.readBytes().decodeToString() }
    }
}

/** A disk that fails: [failRead] and [failWrite] say which of its calls do. */
internal class FailingStore(
    private val store: DataStore<StoredPush>,
    var failRead: Boolean = false,
    var failWrite: Boolean = false
) : DataStore<StoredPush> {
    override val data: Flow<StoredPush>
        get() = if (failRead) kotlinx.coroutines.flow.flow { throw IOException("the disk failed") } else store.data

    override suspend fun updateData(transform: suspend (t: StoredPush) -> StoredPush): StoredPush {
        if (failWrite) throw IOException("the disk failed")
        return store.updateData(transform)
    }
}

/** Notes each call in [log], with the ones [MemorySignInStore] makes, so a test sees their order. */
internal class RecordingPush(private val log: MutableList<String> = mutableListOf()) : PushRegistration {
    val calls: List<String> get() = log

    override suspend fun register() {
        log += "register"
    }

    override fun registerInBackground() {
        log += "registerInBackground"
    }

    override fun onNewToken(token: String) {
        log += "onNewToken $token"
    }

    override suspend fun unregister() {
        log += "unregister"
    }

    override suspend fun forget() {
        log += "forget"
    }

    /** What [finishForgetting] answers, and what it waits for when a test wants to act meanwhile. */
    var finishes = true
    var finishWaits: CompletableDeferred<Unit>? = null

    /** Runs before [finishForgetting] asks whether the device is signed out, to stand for a sign-in just then. */
    var beforeAsking: () -> Unit = {}

    override suspend fun finishForgetting(signedOut: suspend () -> Boolean): Boolean {
        beforeAsking()
        if (!signedOut()) return true
        log += "finishForgetting"
        finishWaits?.await()
        return finishes
    }
}

internal class MemorySignInStore(
    private val log: MutableList<String>,
    private val failure: Exception? = null,
    override val signedIn: Flow<Boolean> = flowOf(true)
) : SignInStore {
    override suspend fun save(pair: TokenPair) {
        failure?.let { throw it }
        log += "save"
    }
}
