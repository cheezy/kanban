package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import com.stridelikeaboss.core.network.generated.models.ApproveReviewRequest
import com.stridelikeaboss.core.network.generated.models.NotificationSettingsUpdate
import com.stridelikeaboss.core.network.generated.models.RequestReviewChangesRequest
import com.stridelikeaboss.core.network.generated.models.UserDeviceUpdate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

/** What the real client writes for a field left unset, and for a required one that is null. */
class RequestBodyTest {
    private val server = MockWebServer()

    @Before
    fun start() {
        server.start()
    }

    @After
    fun stop() {
        server.close()
    }

    @Test
    fun `a settings change sends only what it sets`() = runTest {
        enqueue("updateMyNotificationSettings")

        api().updateMyNotificationSettings(
            NotificationSettingsUpdate(mode = NotificationSettingsUpdate.Mode.decisions, quietHoursEnabled = true)
        )

        assertEquals(
            "PUT /api/me/notification_settings " + """{"mode":"decisions","quiet_hours_enabled":true}""",
            sent()
        )
    }

    @Test
    fun `a settings change with a zone sends time_zone`() = runTest {
        enqueue("updateMyNotificationSettings")

        api().updateMyNotificationSettings(
            NotificationSettingsUpdate(quietHoursEnabled = false, timeZone = "Asia/Kolkata")
        )

        assertEquals(
            "PUT /api/me/notification_settings " + """{"quiet_hours_enabled":false,"time_zone":"Asia/Kolkata"}""",
            sent()
        )
    }

    @Test
    fun `a device update sends only the push token and its environment`() = runTest {
        enqueue("updateCurrentDevice")

        api().updateCurrentDevice(
            UserDeviceUpdate(
                pushToken = "example-token",
                pushEnvironment = UserDeviceUpdate.PushEnvironment.sandbox
            )
        )

        assertEquals(
            "PUT /api/me/devices/current " + """{"push_token":"example-token","push_environment":"sandbox"}""",
            sent()
        )
    }

    @Test
    fun `an empty push token is sent as an empty text`() = runTest {
        enqueue("updateCurrentDevice")

        api().updateCurrentDevice(UserDeviceUpdate(pushToken = ""))

        assertEquals("PUT /api/me/devices/current " + """{"push_token":""}""", sent())
    }

    @Test
    fun `an approval of a review with no request time still sends it as null`() = runTest {
        enqueue("approveMyReview")

        api().approveMyReview(
            REVIEW,
            ApproveReviewRequest(reviewRequestedAt = null, nonce = "example-nonce", signature = "example-signature")
        )

        assertEquals(
            "POST /api/me/reviews/$REVIEW/approve " +
                """{"review_requested_at":null,"nonce":"example-nonce","signature":"example-signature"}""",
            sent()
        )
    }

    @Test
    fun `a request for changes on a review with no request time still sends it as null`() = runTest {
        enqueue("requestMyReviewChanges")

        api().requestMyReviewChanges(
            REVIEW,
            RequestReviewChangesRequest(reviewRequestedAt = null, notes = "Add a test")
        )

        assertEquals(
            "POST /api/me/reviews/$REVIEW/request_changes " +
                """{"review_requested_at":null,"notes":"Add a test"}""",
            sent()
        )
    }

    private fun enqueue(operationId: String) {
        server.enqueue(
            MockResponse.Builder()
                .addHeader("Content-Type", "application/json")
                .body(SharedFixtures.body(operationId))
                .build()
        )
    }

    private fun sent(): String {
        val request = server.takeRequest()
        return "${request.method} ${request.url.encodedPath} ${request.body?.utf8()}"
    }

    private fun api(): StrideApi = ApiClient.create(
        baseUrl = server.url("/").toString(),
        version = AppVersion.of("1.2.3", 42),
        tokens = FakeSessionTokens(),
        update = AppUpdateState { url -> "link:$url" },
        cleanups = emptySet(),
        io = Dispatchers.IO
    )

    private companion object {
        const val REVIEW = 4812
    }
}
