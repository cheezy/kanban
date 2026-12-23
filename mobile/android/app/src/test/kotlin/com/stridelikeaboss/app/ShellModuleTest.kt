package com.stridelikeaboss.app

import com.stridelikeaboss.core.network.StrideApi
import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.models.UserDeviceResponse
import com.stridelikeaboss.core.network.generated.models.UserDeviceUpdate
import java.util.TimeZone
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test

class ShellModuleTest {
    private val before = TimeZone.getDefault()
    private val zones = mutableListOf<String?>()
    private val api = object : StrideApi by FixtureStrideApi() {
        override suspend fun updateCurrentDevice(request: UserDeviceUpdate): UserDeviceResponse {
            zones += request.timeZone
            return FixtureStrideApi().updateCurrentDevice(request)
        }
    }

    @After
    fun restoreZone() {
        TimeZone.setDefault(before)
    }

    @Test
    fun `a refresh after the phone changed its time zone tells the server the new one`() = runTest {
        val router = AppRouter(summary = ShellModule.shellSummary(api))
        TimeZone.setDefault(TimeZone.getTimeZone("Europe/London"))
        router.refresh()

        TimeZone.setDefault(TimeZone.getTimeZone("Asia/Tokyo"))
        router.refresh()

        assertEquals(listOf("Europe/London", "Asia/Tokyo"), zones)
    }

    @Test
    fun `the summary shows while the time zone is still on its way`() = runTest {
        val slow = object : StrideApi by FixtureStrideApi() {
            override suspend fun updateCurrentDevice(request: UserDeviceUpdate): UserDeviceResponse =
                awaitCancellation()
        }
        val router = AppRouter(summary = ShellModule.shellSummary(slow))

        backgroundScope.launch { router.refresh() }
        runCurrent()

        assertEquals("Alex Example", router.uiState.value.person)
    }
}
