package com.stridelikeaboss.app.push

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.stridelikeaboss.core.push.NotifyAnswer
import com.stridelikeaboss.core.push.PushStore
import javax.inject.Provider
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith

/** What the app's graph builds its push registration from. */
@RunWith(AndroidJUnit4::class)
class PushModuleTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()

    @Test
    fun `a refused refresh forgets the push token and no more`() = runTest {
        val push = RecordingPushRegistration()

        PushModule.pushCleanup(Provider { push }).clearForSignOut()

        assertEquals(listOf("forget"), push.calls)
    }

    @Test
    fun `the cleanup builds no registration before a refresh is refused`() {
        var built = false

        PushModule.pushCleanup(
            Provider {
                built = true
                RecordingPushRegistration()
            }
        )

        assertFalse(built)
    }

    @Test
    fun `the push store keeps its file in the folder the backup rules leave out`() = runTest {
        PushModule.pushStore(app).record(NotifyAnswer.NOT_NOW)

        assertEquals(1, app.filesDir.resolve(PushStore.FOLDER).list()?.size)
    }
}
