package com.stridelikeaboss.app.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.work.ListenableWorker
import androidx.work.NetworkType
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.WorkerFactory
import androidx.work.WorkerParameters
import androidx.work.testing.TestListenableWorkerBuilder
import androidx.work.testing.WorkManagerTestInitHelper
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf

/** The 30-minute refresh: what it does, when it repeats, and that it lasts as long as a widget is placed. */
@RunWith(AndroidJUnit4::class)
class DecisionsWidgetWorkerTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()

    @Before
    fun startWorkManager() {
        WorkManagerTestInitHelper.initializeTestWorkManager(context)
    }

    @Test
    fun `the work refreshes the widgets and succeeds`() = runTest {
        var refreshes = 0
        val worker = TestListenableWorkerBuilder<DecisionsWidgetWorker>(context)
            .setWorkerFactory(Counting { refreshes++ })
            .build()

        assertEquals(ListenableWorker.Result.success(), worker.doWork())
        assertEquals(1, refreshes)
    }

    @Test
    fun `the work repeats every 30 minutes`() {
        DecisionsWidgetWorker.schedule(context)

        assertEquals(30 * 60_000L, scheduled().single().periodicityInfo?.repeatIntervalMillis)
    }

    @Test
    fun `the work asks for no network`() {
        DecisionsWidgetWorker.schedule(context)

        assertEquals(NetworkType.NOT_REQUIRED, scheduled().single().constraints.requiredNetworkType)
    }

    @Test
    fun `scheduling twice keeps the work already there`() {
        DecisionsWidgetWorker.schedule(context)
        val first = scheduled().single()

        DecisionsWidgetWorker.schedule(context)

        assertEquals(first.id, scheduled().single().id)
    }

    @Test
    fun `a placed widget starts the work`() {
        send(
            Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, intArrayOf(1))
        )

        assertEquals(1, scheduled().size)
    }

    @Test
    fun `a change of language with no widget placed starts no work`() {
        send(Intent(Intent.ACTION_LOCALE_CHANGED))

        assertTrue(scheduled().isEmpty())
    }

    @Test
    fun `removing the last widget cancels the work`() {
        DecisionsWidgetWorker.schedule(context)

        send(Intent(AppWidgetManager.ACTION_APPWIDGET_DISABLED))

        assertEquals(WorkInfo.State.CANCELLED, scheduled().single().state)
    }

    /** Android's own broadcast to the receiver the manifest names. */
    private fun send(intent: Intent) {
        context.sendBroadcast(intent.setClass(context, DecisionsWidgetReceiver::class.java))
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun scheduled(): List<WorkInfo> =
        WorkManager.getInstance(context).getWorkInfosForUniqueWork(DecisionsWidgetWorker.NAME).get()

    private class Counting(private val refresh: () -> Unit) : WorkerFactory() {
        override fun createWorker(
            appContext: Context,
            workerClassName: String,
            workerParameters: WorkerParameters
        ): ListenableWorker = DecisionsWidgetWorker(appContext, workerParameters) { refresh() }
    }
}
