package com.stridelikeaboss.core.push

import android.content.Context
import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.apiCall
import com.stridelikeaboss.core.network.generated.models.UserDeviceUpdate
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * [PushRegistration] over the one [StrideApi]. It keeps a digest of the token
 * the server took, so a start with the same token sends nothing. [epoch] moves
 * when a session ends, and a send that set out before then records nothing.
 *
 * [forget] must not take [sending]: a send whose refresh is refused runs it,
 * through [PushCleanup], while that send still holds the lock.
 */
public class DevicePushRegistration internal constructor(
    private val api: StrideApi,
    private val tokens: PushTokens,
    private val store: PushStore,
    private val access: NotificationAccess,
    private val environment: PushEnvironment,
    private val retry: DeletionRetry,
    private val scope: CoroutineScope
) : PushRegistration {
    private val sending = Mutex()

    /**
     * Held while [finishForgetting] asks who is signed in and starts the deletion. A sign-in is saved
     * before it registers, so its [register] comes first and is seen, or waits and asks for the next token.
     */
    private val finishing = Mutex()
    private val epoch = AtomicInteger()

    /** Counts the sends, so a deletion that ends after a newer one says nothing about its token. */
    private val sends = AtomicInteger()

    /** Set by [unregister], so the [forget] after it deletes the token when the disk took no note of it. */
    @Volatile
    private var deletionDue = false

    /** Google Play services can take long over a token, so it is asked for outside the locks. */
    override suspend fun register() {
        val started = finishing.withLock { epoch.get() }
        if (!allowed()) return
        val token = tokens.current() ?: return
        send(token, started)
    }

    override fun registerInBackground() {
        scope.launch { register() }
    }

    override fun onNewToken(token: String) {
        val started = epoch.get()
        scope.launch { if (allowed()) send(token, started) }
    }

    /**
     * Waits for a send on its way, so the empty token lands last. The epoch
     * moves again before the lock opens, which stops a send that queued behind it.
     */
    override suspend fun unregister() {
        epoch.incrementAndGet()
        deletionDue = true
        kept { store.oweDeletion() }
        sending.withLock {
            put(UserDeviceUpdate(pushToken = ""))
            epoch.incrementAndGet()
        }
        forgetDigest()
    }

    override suspend fun forget() {
        if (!owesDeletion()) return
        retry.schedule()
        deleteToken()
    }

    override suspend fun finishForgetting(signedOut: suspend () -> Boolean): Boolean {
        finishing.withLock {
            if (!signedOut() || !owesDeletion()) return true
            deleteToken()
        }
        return tokens.deleted()
    }

    /** Ends the session's sends, and says whether its token is still to be deleted. */
    private suspend fun owesDeletion(): Boolean {
        epoch.incrementAndGet()
        val owed = forgetDigest() || deletionDue
        deletionDue = false
        return owed
    }

    /** Offline the deletion fails and stays owed, so [retry] or the next [forget] tries it again. */
    private fun deleteToken() {
        val before = sends.get()
        tokens.delete { scope.launch { kept { store.deletionDone { sends.get() == before } } } }
    }

    /**
     * Android's own switch, and below Android 13, which asks for no permission
     * and has that switch on from the start, the person's Turn on as well.
     */
    private suspend fun allowed(): Boolean = access.enabled() && (access.asksPermission || turnedOn())

    private suspend fun turnedOn(): Boolean = try {
        store.answer() == NotifyAnswer.TURNED_ON
    } catch (_: PushStoreException) {
        false
    }

    private suspend fun send(token: String, started: Int) {
        sending.withLock {
            val digest = digestOf(token)
            if (epoch.get() != started || digest == keptDigest()) return
            sends.incrementAndGet()
            // Before the request: its answer can be lost after the server took the token.
            kept { store.oweDeletion() }
            if (put(UserDeviceUpdate(pushToken = token, pushEnvironment = environment.wire))) {
                kept { store.recordDigest(digest) { epoch.get() == started } }
            }
        }
    }

    private suspend fun put(update: UserDeviceUpdate): Boolean = apiCall({
        api.updateCurrentDevice(update)
        true
    }) { false }

    /** A digest that cannot be read counts as none, so the token is sent once more than needed. */
    private suspend fun keptDigest(): String? = try {
        store.digest()
    } catch (_: PushStoreException) {
        null
    }

    /** A write the disk refuses costs one more send or deletion later, and stops nothing now. */
    private suspend fun kept(write: suspend () -> Unit) {
        try {
            write()
        } catch (_: PushStoreException) {
            // Said above.
        }
    }

    /** Whether a token may have been registered: a digest that cannot be dropped counts as one. */
    private suspend fun forgetDigest(): Boolean = try {
        store.forgetDigest()
    } catch (_: PushStoreException) {
        true
    }

    /** The environment is part of it, so the same token in the other project is sent again. */
    private fun digestOf(token: String): String = MessageDigest.getInstance("SHA-256")
        .digest("${environment.wire.value}:$token".toByteArray())
        .joinToString("") { byte -> "%02x".format(byte) }

    public companion object {
        /** The app's one registration, over Firebase; [scope] lives as long as the process. */
        public fun create(
            context: Context,
            api: StrideApi,
            store: PushStore,
            access: NotificationAccess,
            environment: PushEnvironment,
            scope: CoroutineScope
        ): PushRegistration = DevicePushRegistration(
            api = api,
            tokens = FirebasePushTokens.create(context),
            store = store,
            access = access,
            environment = environment,
            retry = JobDeletionRetry(context),
            scope = scope
        )
    }
}
