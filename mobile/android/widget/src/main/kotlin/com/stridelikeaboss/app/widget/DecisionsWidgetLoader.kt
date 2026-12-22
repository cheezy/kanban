package com.stridelikeaboss.app.widget

import android.content.Context
import android.os.UserManager
import androidx.datastore.core.DataStore
import androidx.glance.state.GlanceStateDefinition
import com.stridelikeaboss.core.data.WaitingDecisions
import com.stridelikeaboss.core.data.waitingDecisions
import java.io.File
import java.time.Clock
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow

/**
 * Reads what the widget shows from the phone alone. It asks for the unlock
 * first, then the sign-in, then the cache, so a signed-out phone never opens
 * the cache.
 */
internal class DecisionsWidgetLoader(
    private val isUnlocked: () -> Boolean,
    private val signedIn: Flow<Boolean>,
    private val decisions: suspend () -> WaitingDecisions?,
    private val clock: Clock
) {
    /** Never fails: a store that cannot be read is [DecisionsWidgetData.Unavailable], not signed out. */
    suspend fun load(): DecisionsWidgetData {
        if (!isUnlocked()) return DecisionsWidgetData.Unavailable
        return try {
            if (signedIn.first()) cached() else DecisionsWidgetData.SignedOut
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            DecisionsWidgetData.Unavailable
        }
    }

    private suspend fun cached(): DecisionsWidgetData =
        decisions()?.let { list -> DecisionsWidgetData.of(list, clock.instant()) } ?: DecisionsWidgetData.NotLoaded

    companion object {
        fun of(context: Context): DecisionsWidgetLoader {
            val source = context.decisionsWidget.source()
            return DecisionsWidgetLoader(
                isUnlocked = { context.getSystemService(UserManager::class.java).isUserUnlocked },
                signedIn = source.signedIn,
                decisions = source.cache::waitingDecisions,
                clock = source.clock
            )
        }
    }
}

/**
 * Hands Glance the loader's answer as the widget's state. Glance reads it
 * again at each update, a running session included, so a refresh always draws
 * what the stores hold now; nothing is kept in a file.
 */
internal class DecisionsWidgetState(private val load: suspend (Context) -> DecisionsWidgetData) :
    GlanceStateDefinition<DecisionsWidgetData> {
    override suspend fun getDataStore(context: Context, fileKey: String): DataStore<DecisionsWidgetData> =
        object : DataStore<DecisionsWidgetData> {
            override val data: Flow<DecisionsWidgetData> = flow { emit(load(context)) }

            override suspend fun updateData(
                transform: suspend (t: DecisionsWidgetData) -> DecisionsWidgetData
            ): DecisionsWidgetData = error("The widget only shows what the app stored")
        }

    /** Glance deletes this file with the widget; none is ever written. */
    override fun getLocation(context: Context, fileKey: String): File =
        File(context.noBackupFilesDir, "widget-$fileKey")
}
