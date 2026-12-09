package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import java.time.Instant
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** Every ISO 8601 form the API sends a date in reads as the same instant. */
@RunWith(Parameterized::class)
internal class FixtureDecodingDatesTest(private val text: String, private val expected: String) {
    @Test
    fun `reads an ISO 8601 date with an offset`() = runTest {
        val decisions = SharedFixtureFiles.changingFirstItem("listMyDecisions") {
            put("since", JsonPrimitive(text))
        }
        val api = FixtureStrideApi(replacing = mapOf("listMyDecisions" to decisions))

        val since = api.listMyDecisions().`data`.items.first().since

        assertEquals(Instant.parse(expected), since?.toInstant())
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun dates(): List<Array<String>> = listOf(
            arrayOf("2026-11-25T15:00:00Z", "2026-11-25T15:00:00Z"),
            arrayOf("2026-11-25T10:00:00-05:00", "2026-11-25T15:00:00Z"),
            arrayOf("2026-11-25T15:00:00.250Z", "2026-11-25T15:00:00.250Z"),
            arrayOf("2026-11-25T15:00:00.250000Z", "2026-11-25T15:00:00.250Z"),
            arrayOf("2026-11-25T16:30:00.250000+01:30", "2026-11-25T15:00:00.250Z")
        )
    }
}
