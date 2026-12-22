package com.stridelikeaboss.app.widget

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import androidx.glance.appwidget.GlanceAppWidgetManager
import com.stridelikeaboss.core.push.WidgetRefresher
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/**
 * Draws the placed widgets again from the phone's own stores, on [scope],
 * which is the process's. With none placed it touches neither Glance nor
 * WorkManager, so an app without the widget starts and stores nothing for it.
 */
public class DecisionsWidgetRefresher internal constructor(
    private val scope: CoroutineScope,
    private val placed: () -> List<Int>,
    private val update: suspend (Int) -> Unit
) : WidgetRefresher {
    override fun refresh() {
        scope.launch { updatePlaced() }
    }

    /** One widget that fails, as one removed meanwhile does, leaves the rest updated. */
    internal suspend fun updatePlaced() {
        for (id in placed()) {
            try {
                update(id)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                continue
            }
        }
    }

    public companion object {
        public fun create(context: Context, scope: CoroutineScope): DecisionsWidgetRefresher {
            val app = context.applicationContext
            return DecisionsWidgetRefresher(
                scope = scope,
                placed = { placedIds(app) },
                update = { id -> DecisionsWidget().update(app, GlanceAppWidgetManager(app).getGlanceIdBy(id)) }
            )
        }

        /** Android has no widget service on a device whose launcher takes no widgets. */
        private fun placedIds(context: Context): List<Int> = context.getSystemService(AppWidgetManager::class.java)
            ?.getAppWidgetIds(ComponentName(context, DecisionsWidgetReceiver::class.java))
            ?.toList()
            .orEmpty()
    }
}
