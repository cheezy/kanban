package com.stridelikeaboss.app.push

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.Context
import android.content.ContextWrapper
import android.net.NetworkCapabilities
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.push.DevicePushRegistration
import com.stridelikeaboss.core.push.PushEnvironment
import com.stridelikeaboss.core.push.PushStore
import com.stridelikeaboss.core.push.SystemNotificationAccess
import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The job a sign-out leaves for a push token still to be deleted, in the
 * device's own JobScheduler, which refuses one the manifest does not allow.
 */
@RunWith(AndroidJUnit4::class)
internal class PushDeletionJobTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val jobs = context.getSystemService(JobScheduler::class.java)

    /** A folder for each test: DataStore refuses a second store on one file while the first is still closing. */
    private val folder = Files.createTempDirectory(context.cacheDir.toPath(), "push-deletion").toFile()
    private val scope = CoroutineScope(SupervisorJob())

    @After
    fun cleanUp() {
        jobs.cancelAll()
        scope.cancel()
        folder.deleteRecursively()
    }

    @Test
    fun aSignOutLeavesAJobThatOutlivesARestartAndNeedsTheInternet() = runTest {
        val job = signedOut()

        assertTrue(job.isPersisted)
        assertTrue(job.requiredNetwork!!.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED))
    }

    @Test
    fun theJobRunsAndEndsOnASignedOutDevice() = runTest {
        val job = signedOut()

        val answer = shell("cmd jobscheduler run -f ${context.packageName} ${job.id}")

        assertTrue(answer, answer.startsWith("Running job"))
        assertEquals(emptyList<Int>(), pendingOnceEnded())
    }

    /** The one job left by a sign-out over a push store of the test's own. */
    private suspend fun signedOut(): JobInfo {
        assertNull("another test left a job", jobs.allPendingJobs.firstOrNull())
        val push = DevicePushRegistration.create(
            context = context,
            api = FixtureStrideApi(),
            store = PushStore.create(ownFiles()),
            access = SystemNotificationAccess(context),
            environment = PushEnvironment.SANDBOX,
            scope = scope
        )
        push.unregister()
        push.forget()
        val job = jobs.allPendingJobs.singleOrNull()
        assertNotNull("the device took the job", job)
        return job!!
    }

    /** DataStore refuses a second store on the app's own file. */
    private fun ownFiles(): Context = object : ContextWrapper(context) {
        override fun getFilesDir(): File = folder
    }

    /** The jobs left once the run has ended, or at the time limit. */
    private fun pendingOnceEnded(): List<Int> {
        val limit = SystemClock.uptimeMillis() + WAIT_MILLIS
        while (jobs.allPendingJobs.isNotEmpty() && SystemClock.uptimeMillis() < limit) {
            instrumentation.waitForIdleSync()
        }
        return jobs.allPendingJobs.map { job -> job.id }
    }

    private fun shell(command: String): String =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command))
            .use { stream -> stream.readBytes().decodeToString().trim() }

    private companion object {
        const val WAIT_MILLIS = 10_000L
    }
}
