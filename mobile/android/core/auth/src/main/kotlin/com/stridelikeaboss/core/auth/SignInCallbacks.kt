package com.stridelikeaboss.core.auth

import java.net.URI
import java.net.URISyntaxException
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine

/**
 * Hands a callback to the sign-in waiting on it. At most one attempt waits; a
 * new attempt replaces the old one, whose code the server would bind to the
 * old verifier anyway. It holds nothing on disk, so the app still starts with
 * nothing stored.
 */
public class SignInCallbacks(private val server: ServerConfig) {
    private class Waiting(val attempt: OAuthAttempt, val onResult: (CallbackResult) -> Unit)

    private val waiting = AtomicReference<Waiting?>(null)

    /**
     * Waits for [attempt]'s callback. An attempt it replaces gets
     * [CallbackResult.Cancelled], so a caller suspended on it always resumes.
     */
    public fun begin(attempt: OAuthAttempt, onResult: (CallbackResult) -> Unit) {
        waiting.getAndSet(Waiting(attempt, onResult))?.onResult?.invoke(CallbackResult.Cancelled)
    }

    /**
     * Stops waiting for [attempt]. A later press's attempt keeps waiting, so a
     * late cancel from an earlier press cannot end it.
     */
    internal fun cancel(attempt: OAuthAttempt) {
        val current = waiting.get()
        if (current?.attempt === attempt) waiting.compareAndSet(current, null)
    }

    /**
     * Waits for [attempt]'s callback and gives its result. [onWaiting] runs
     * once the attempt waits, so a callback it causes is never missed. A
     * caller that stops waiting, cancelled or not, calls [cancel].
     */
    internal suspend fun await(attempt: OAuthAttempt, onWaiting: () -> Unit): CallbackResult =
        suspendCancellableCoroutine { continuation ->
            begin(attempt) { result -> continuation.resume(result) }
            onWaiting()
        }

    /**
     * Ends the waiting attempt with [result], for an end no callback brings:
     * the browser closed, or never opened. A callback that got there first
     * wins, and with none waiting nothing happens.
     */
    internal fun end(result: CallbackResult) {
        waiting.getAndSet(null)?.onResult?.invoke(result)
    }

    /**
     * A waiting attempt gets the callback's result once, and stops waiting,
     * but only for a callback it owns: the callback activity is exported, so
     * any app can send it a made-up callback, which must not end the real
     * sign-in. With none waiting, or for a callback the attempt does not own,
     * a callback on the Stride server opens on the web with `web=1`, as the
     * iOS app's router does; anything else opens the app.
     */
    public fun receive(callback: String): CallbackRoute {
        val current = waiting.get()
        val taken = current != null && current.attempt.owns(callback) && waiting.compareAndSet(current, null)
        if (!taken) return outsideSignIn(callback)
        current.onResult(current.attempt.check(callback))
        return CallbackRoute.Answered
    }

    private fun outsideSignIn(callback: String): CallbackRoute =
        OnWeb.mark(callback, server)?.let { CallbackRoute.OpenOnWeb(it) } ?: CallbackRoute.OpenApp
}

/** Where the app goes after a callback reached it. */
public sealed interface CallbackRoute {
    /** The waiting sign-in took the callback; show the app. */
    public data object Answered : CallbackRoute

    /** No sign-in was waiting: open this marked page in a browser. */
    public data class OpenOnWeb(val url: String) : CallbackRoute

    /** No sign-in was waiting and the link is not a Stride page: show the app. */
    public data object OpenApp : CallbackRoute
}

/**
 * Marks a Stride page to open on the web with `web=1`. Android's intent filters
 * cannot exclude a query the way the iOS app's apple-app-site-association file
 * does, so the caller opens the marked page in a named browser, never through
 * an intent the verified App Link would answer again.
 */
public object OnWeb {
    private const val MARK = "web=1"

    /** The URL with `web=1` added, as it is when already marked, or null when it is not a Stride page. */
    public fun mark(url: String, server: ServerConfig): String? {
        val uri =
            try {
                URI(url)
            } catch (_: URISyntaxException) {
                return null
            }
        val isStridePage = server.scheme == "https" && uri.scheme == "https" && uri.rawAuthority == server.host
        val items = QueryItems.parse(uri.rawQuery)
        return when {
            !isStridePage -> null
            items != null && items.has("web", "1") -> url
            else -> addMark(url, uri.rawQuery)
        }
    }

    private fun addMark(url: String, rawQuery: String?): String {
        val hash = url.indexOf('#')
        val beforeFragment = if (hash < 0) url else url.substring(0, hash)
        val fragment = if (hash < 0) "" else url.substring(hash)
        val separator = if (rawQuery.isNullOrEmpty()) (if (beforeFragment.endsWith('?')) "" else "?") else "&"
        return "$beforeFragment$separator$MARK$fragment"
    }
}
