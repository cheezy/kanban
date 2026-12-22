package com.stridelikeaboss.core.push

import android.content.Context
import com.google.android.gms.tasks.Task
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.tasks.await

/**
 * Firebase Cloud Messaging's token for this device. There is none while the
 * build names no Firebase project, or while Google Play services is missing or
 * out of date; asking again later is all the app can do about either.
 */
internal class FirebasePushTokens(private val ask: () -> Task<String>?, private val drop: () -> Task<Void>?) :
    PushTokens {
    /** The last deletion: Firebase hands out the old token until it is done. */
    @Volatile
    private var dropping: Task<Void>? = null

    override suspend fun current(): String? {
        settle { dropping }
        return settle(ask)
    }

    override fun delete(done: () -> Unit) {
        val deletion = started(drop)
        dropping = deletion
        deletion?.addOnSuccessListener({ it.run() }) { done() }
    }

    /** With no Firebase, or one that refused at once, no push can come and no wait would help. */
    override suspend fun deleted(): Boolean {
        val deletion = dropping ?: return true
        settle { deletion }
        return deletion.isSuccessful
    }

    /** What the task [start] gives comes to, or null when it fails. */
    private suspend fun <T> settle(start: () -> Task<T>?): T? {
        val task = started(start) ?: return null
        return try {
            task.await()
        } catch (_: CancellationException) {
            // A task Firebase cancelled is a failure; a caller that was cancelled stops here.
            currentCoroutineContext().ensureActive()
            null
        } catch (_: Exception) {
            null
        }
    }

    /** Firebase refuses some calls at once: with a build value it cannot use, or no Google Play services. */
    private fun <T> started(start: () -> Task<T>?): Task<T>? = try {
        start()
    } catch (_: IllegalStateException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    } catch (_: SecurityException) {
        null
    }

    companion object {
        /** Firebase's newer registration sends an installation id, which the server does not address pushes by. */
        @Suppress("DEPRECATION")
        fun create(context: Context): FirebasePushTokens {
            fun messaging(): FirebaseMessaging? =
                if (FirebaseApp.getApps(context).isEmpty()) null else FirebaseMessaging.getInstance()
            return FirebasePushTokens(ask = { messaging()?.token }, drop = { messaging()?.deleteToken() })
        }
    }
}
