package com.stridelikeaboss.core.push

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.TokenStoreException
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** Has a deletion that may fail now finished later; [JobDeletionRetry] is the app's one. */
internal fun interface DeletionRetry {
    fun schedule()
}

/**
 * Asks Android to run [PushDeletionJob] once a network reaches the internet,
 * which a captive portal's does not before the person has signed in to it.
 * Android keeps the job when the app is closed and when the phone restarts.
 */
internal class JobDeletionRetry(private val context: Context) : DeletionRetry {
    override fun schedule() {
        context.getSystemService(JobScheduler::class.java).schedule(
            JobInfo.Builder(JOB_ID, ComponentName(context, PushDeletionJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setMinimumLatency(WAIT_MILLIS)
                .setPersisted(true)
                .build()
        )
    }

    companion object {
        const val JOB_ID = 2857

        /** Lets the deletion just started, and the sign-out or sign-in around it, end first. */
        const val WAIT_MILLIS = 30_000L
    }
}

/**
 * Finishes the deletion a session that ended still owes, and runs again later,
 * at Android's growing intervals, while it fails. A new session keeps its
 * token: the job then has nothing to do.
 */
@AndroidEntryPoint
internal class PushDeletionJob : JobService() {
    @Inject
    lateinit var push: PushRegistration

    @Inject
    lateinit var session: SessionTokens

    // Not the immediate dispatcher: Android must hear that the job started before it hears that it finished.
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var running: Job? = null

    override fun onStartJob(params: JobParameters?): Boolean {
        running = scope.launch { jobFinished(params, !finished()) }
        return true
    }

    /** Android stops the job when the network goes, so it asks to run again. */
    override fun onStopJob(params: JobParameters?): Boolean {
        running?.cancel()
        return true
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private suspend fun finished(): Boolean = try {
        session.read() != null || push.finishForgetting()
    } catch (_: TokenStoreException) {
        false
    }
}
