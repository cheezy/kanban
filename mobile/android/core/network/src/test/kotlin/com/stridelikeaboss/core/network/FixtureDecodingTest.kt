package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/**
 * Every file in `mobile/shared/fixtures` decodes through [FixtureStrideApi]
 * with the generated types, and encodes back to the same JSON, so a value the
 * generated types drop or change fails, not only one they refuse.
 */
@RunWith(Parameterized::class)
internal class FixtureDecodingTest(private val name: String) {
    @Test
    fun `every shared fixture decodes with the generated types`() = runTest {
        val call = FixtureOperations.call(name)
        assertNotNull("$name.json has no operation that decodes it", call)

        val encoded = roundTrip(call!!, FixtureStrideApi())

        assertEquals(fixture(), SharedFixtureFiles.normalised(encoded))
    }

    @Test
    fun `every shared fixture decodes through the generated client's own methods`() = runTest {
        val call = FixtureOperations.call(name)
        assertNotNull("$name.json has no operation that decodes it", call)

        val encoded = roundTrip(call!!, GeneratedClientStrideApi(SharedFixtures.body(name)))

        assertEquals(fixture(), SharedFixtureFiles.normalised(encoded))
    }

    private fun fixture() =
        SharedFixtureFiles.normalised(SharedFixtures.json.parseToJsonElement(SharedFixtures.body(name)))

    private suspend fun <T> roundTrip(call: FixtureCall<T>, api: StrideApi) =
        SharedFixtures.json.encodeToJsonElement(call.serializer, call.call(api))

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun fixtures(): List<String> = SharedFixtureFiles.names
    }
}
