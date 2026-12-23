package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.generated.models.UserDeviceResponse
import com.stridelikeaboss.core.network.generated.models.UserDeviceUpdate
import java.io.IOException
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

class DeviceZoneTest {
    private class RecordingApi(private val fixtures: StrideApi = FixtureStrideApi()) : StrideApi by fixtures {
        val sent = mutableListOf<UserDeviceUpdate>()
        var fails = false

        override suspend fun updateCurrentDevice(request: UserDeviceUpdate): UserDeviceResponse {
            sent += request
            if (fails) throw IOException("no network")
            return fixtures.updateCurrentDevice(request)
        }
    }

    private val api = RecordingApi()
    private var here = "Europe/London"
    private val zone = DeviceZone(api) { here }

    @Test
    fun `the zone alone is sent, once while it stays the same`() = runTest {
        zone.tell()
        zone.tell()

        assertEquals(listOf(UserDeviceUpdate(timeZone = "Europe/London")), api.sent)
    }

    @Test
    fun `a zone that changed is sent again`() = runTest {
        zone.tell()
        here = "America/New_York"
        zone.tell()

        assertEquals(listOf("Europe/London", "America/New_York"), api.sent.map { update -> update.timeZone })
    }

    @Test
    fun `a zone the server did not take is sent the next time`() = runTest {
        api.fails = true
        zone.tell()
        api.fails = false
        zone.tell()
        zone.tell()

        assertEquals(2, api.sent.size)
    }
}
