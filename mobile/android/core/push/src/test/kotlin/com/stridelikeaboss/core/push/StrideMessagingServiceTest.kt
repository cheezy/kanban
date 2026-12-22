package com.stridelikeaboss.core.push

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** The app's ReleaseManifestTest checks how the service and Firebase are declared. */
@RunWith(AndroidJUnit4::class)
class StrideMessagingServiceTest {
    @Test
    fun `a new token goes to the registration`() {
        val push = RecordingPush()
        val service = StrideMessagingService()
        service.push = push

        service.onNewToken("example-token")

        assertEquals(listOf("onNewToken example-token"), push.calls)
    }
}
