package com.stridelikeaboss.core.push

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.Context
import android.net.NetworkCapabilities
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.auth.SessionTokens
import com.stridelikeaboss.core.auth.TokenPair
import com.stridelikeaboss.core.auth.TokenStoreException
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf

/** When Android runs the job, and what the job does then; the app's ReleaseManifestTest checks how it is declared. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class PushDeletionJobTest {
    private val main = StandardTestDispatcher()
    private val push = RecordingPush()
    private val session = FakeSession(pair = null)

    @Before
    fun setMain() {
        Dispatchers.setMain(main)
    }

    @After
    fun resetMain() {
        Dispatchers.resetMain()
    }

    @Test
    fun `the job waits for a network that reaches the internet`() {
        val network = scheduled().requiredNetwork

        assertEquals(true, network?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED))
    }

    @Test
    fun `the job is kept when the phone restarts`() {
        assertTrue(scheduled().isPersisted)
    }

    @Test
    fun `the job leaves the deletion just started time to end`() {
        assertEquals(JobDeletionRetry.WAIT_MILLIS, scheduled().minLatencyMillis)
    }

    @Test
    fun `two sign-outs leave one job`() {
        scheduled()

        assertEquals(1, pending().size)
    }

    @Test
    fun `signed out the job deletes the token and is done`() = runTest(main) {
        val job = started()
        assertFalse(shadowOf(job).isJobFinished)
        runCurrent()

        assertEquals(listOf("finishForgetting"), push.calls)
        assertTrue(shadowOf(job).isJobFinished)
        assertFalse(shadowOf(job).isRescheduleNeeded)
    }

    @Test
    fun `a deletion that fails has the job run again`() = runTest(main) {
        push.finishes = false

        val job = started()
        runCurrent()

        assertTrue(shadowOf(job).isRescheduleNeeded)
    }

    @Test
    fun `signed in again the job leaves the new token and is done`() = runTest(main) {
        session.pair = TokenPair("example-access", "example-refresh")

        val job = started()
        runCurrent()

        assertEquals(emptyList<String>(), push.calls)
        assertTrue(shadowOf(job).isJobFinished)
        assertFalse(shadowOf(job).isRescheduleNeeded)
    }

    @Test
    fun `a sign-in after the job started keeps the new token`() = runTest(main) {
        push.beforeAsking = { session.pair = TokenPair("example-access", "example-refresh") }

        val job = started()
        runCurrent()

        assertEquals(emptyList<String>(), push.calls)
        assertTrue(shadowOf(job).isJobFinished)
        assertFalse(shadowOf(job).isRescheduleNeeded)
    }

    @Test
    fun `a session that cannot be read keeps the token and has the job run again`() = runTest(main) {
        val job = started(
            object : SessionTokens by session {
                override suspend fun read(): TokenPair? = throw TokenStoreException(IOException("not now"))
            }
        )
        runCurrent()

        assertEquals(emptyList<String>(), push.calls)
        assertTrue(shadowOf(job).isRescheduleNeeded)
    }

    @Test
    fun `a job Android stops ends there and runs again`() = runTest(main) {
        push.finishWaits = CompletableDeferred()
        val job = started()
        runCurrent()

        assertTrue(job.onStopJob(null))
        push.finishWaits?.complete(Unit)
        runCurrent()

        assertFalse(shadowOf(job).isJobFinished)
    }

    @Test
    fun `a job whose service ends stops with it`() = runTest(main) {
        push.finishWaits = CompletableDeferred()
        val job = started()
        runCurrent()

        job.onDestroy()
        push.finishWaits?.complete(Unit)
        runCurrent()

        assertFalse(shadowOf(job).isJobFinished)
    }

    private fun started(tokens: SessionTokens = session): PushDeletionJob {
        val job = PushDeletionJob()
        job.push = push
        job.session = tokens
        assertTrue(job.onStartJob(null))
        return job
    }

    /** The job as Android holds it, after two sign-outs. */
    private fun scheduled(): JobInfo {
        val context = ApplicationProvider.getApplicationContext<Context>()
        repeat(2) { JobDeletionRetry(context).schedule() }
        return pending().first()
    }

    private fun pending(): List<JobInfo> = ApplicationProvider.getApplicationContext<Context>()
        .getSystemService(JobScheduler::class.java).allPendingJobs
}
