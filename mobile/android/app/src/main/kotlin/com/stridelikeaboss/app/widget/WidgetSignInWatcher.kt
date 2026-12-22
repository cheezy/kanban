package com.stridelikeaboss.app.widget

import com.stridelikeaboss.core.auth.TokenStoreException
import com.stridelikeaboss.core.push.WidgetRefresher
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.retryWhen
import kotlinx.coroutines.launch

/**
 * Draws the widget again when the person signs in or out, whatever screen or
 * refused refresh did it, for as long as the process runs. [signedIn] is the
 * token store's own answer. At signed out it runs [onSignedOut] too, which
 * takes the last person's notifications off the phone.
 */
internal class WidgetSignInWatcher(
    private val signedIn: Flow<Boolean>,
    private val widgets: WidgetRefresher,
    private val scope: CoroutineScope,
    private val onSignedOut: () -> Unit = {}
) {
    private val started = AtomicBoolean(false)

    /** Starts the one watch; a second call does nothing. */
    fun start() {
        if (!started.compareAndSet(false, true)) return
        scope.launch {
            signedIn
                .retryWhen { cause, attempt ->
                    (cause is TokenStoreException).also { retries -> if (retries) delay(pause(attempt)) }
                }
                .collect { signedIn ->
                    if (!signedIn) onSignedOut()
                    widgets.refresh()
                }
        }
    }

    /** A store that cannot be read is asked again after a second, then twice as long each time, to five minutes. */
    private fun pause(attempt: Long): Duration =
        minOf(FIRST_PAUSE * (1 shl attempt.coerceAtMost(MAX_DOUBLINGS).toInt()), LONGEST_PAUSE)

    companion object {
        val FIRST_PAUSE = 1.seconds
        val LONGEST_PAUSE = 5.minutes
        private const val MAX_DOUBLINGS = 10L
    }
}
