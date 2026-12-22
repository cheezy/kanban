package com.stridelikeaboss.app.widget

import android.content.Context
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/**
 * Refreshes the placed widgets every 30 minutes, so an age such as "Updated 1d
 * ago" moves on while the app is closed. It reads the phone's stores only and
 * so asks for no network.
 */
internal class DecisionsWidgetWorker(
    context: Context,
    parameters: WorkerParameters,
    private val refresh: suspend () -> Unit
) : CoroutineWorker(context, parameters) {
    /** The constructor WorkManager calls. */
    constructor(context: Context, parameters: WorkerParameters) : this(
        context,
        parameters,
        { context.decisionsWidget.refresher().updatePlaced() }
    )

    override suspend fun doWork(): Result {
        refresh()
        return Result.success()
    }

    companion object {
        const val NAME = "decisions-widget"
        const val MINUTES = 30L

        /** Starts the repeating work, or keeps the one already there. */
        fun schedule(context: Context) {
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                NAME,
                ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<DecisionsWidgetWorker>(MINUTES, TimeUnit.MINUTES).build()
            )
        }

        fun cancel(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork(NAME)
        }
    }
}
