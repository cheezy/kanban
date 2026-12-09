package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.SharedFixtures
import com.stridelikeaboss.core.network.generated.models.Error as ApiError
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** The contract documents an error's `documentation` as several types, so each shape decodes. */
@RunWith(Parameterized::class)
internal class ErrorBodyDecodingTest(private val documentation: String) {
    @Test
    fun `an error body decodes whatever its documentation is`() {
        val error =
            SharedFixtures.json.decodeFromString(
                ApiError.serializer(),
                """{"error": "Not found", "documentation": $documentation}"""
            )

        assertEquals("Not found", error.error)
        assertEquals(SharedFixtures.json.parseToJsonElement(documentation), error.documentation)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun shapes(): List<String> = listOf("\"a link\"", "[\"a\", \"b\"]", "{\"a\": \"b\"}")
    }
}
