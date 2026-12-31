package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import com.stridelikeaboss.core.network.generated.models.MeGoalFollowRequest
import com.stridelikeaboss.core.network.generated.models.MeGoalFollowTokenRequest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

/** What the real client sends to follow a goal on this device, and what it reads back. */
class GoalFollowRequestTest {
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
    fun `following a goal from Android sends an empty object`() = runTest {
        answerFollow()

        api().followMyGoal(GOAL)

        assertEquals("POST /api/me/goals/$GOAL/follow {}", sent())
    }

    @Test
    fun `following with a token sends it with its environment`() = runTest {
        answerFollow()

        api().followMyGoal(
            GOAL,
            MeGoalFollowRequest(
                activityToken = "example-token",
                environment = MeGoalFollowRequest.Environment.sandbox
            )
        )

        assertEquals(
            "POST /api/me/goals/$GOAL/follow " + """{"activity_token":"example-token","environment":"sandbox"}""",
            sent()
        )
    }

    @Test
    fun `the answer says which goal the device follows and when that ends`() = runTest {
        answerFollow()

        val follow = api().followMyGoal(GOAL).`data`

        assertEquals("4790 2026-12-31T21:15Z", "${follow.goalId} ${follow.endsAt}")
    }

    @Test
    fun `a new token goes to the goal's follow`() = runTest {
        answerNoContent()

        api().replaceMyGoalFollowToken(
            GOAL,
            MeGoalFollowTokenRequest(
                activityToken = "newer-token",
                environment = MeGoalFollowTokenRequest.Environment.production
            )
        )

        assertEquals(
            "PUT /api/me/goals/$GOAL/follow " + """{"activity_token":"newer-token","environment":"production"}""",
            sent()
        )
    }

    @Test
    fun `stopping deletes the goal's follow`() = runTest {
        answerNoContent()

        api().stopFollowingMyGoal(GOAL)

        val request = server.takeRequest()
        assertEquals("DELETE /api/me/goals/$GOAL/follow", "${request.method} ${request.url.encodedPath}")
    }

    private fun answerFollow() {
        server.enqueue(
            MockResponse.Builder()
                .addHeader("Content-Type", "application/json")
                .body(SharedFixtures.body("followMyGoal"))
                .build()
        )
    }

    private fun answerNoContent() {
        server.enqueue(MockResponse.Builder().code(NO_CONTENT).build())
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
        const val GOAL = 4790
        const val NO_CONTENT = 204
    }
}
