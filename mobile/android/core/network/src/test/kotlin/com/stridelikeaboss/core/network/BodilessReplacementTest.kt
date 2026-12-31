package com.stridelikeaboss.core.network

import com.stridelikeaboss.core.network.fixtures.FixtureStrideApi
import com.stridelikeaboss.core.network.fixtures.StrideApiOperations
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** An operation with no shared fixture reads no body, so a replacement for it would be ignored. */
@RunWith(Parameterized::class)
internal class BodilessReplacementTest(private val operationId: String) {
    @Test
    fun `a replacement for an operation that answers with no JSON body is refused`() {
        val refused =
            assertThrows(IllegalArgumentException::class.java) {
                FixtureStrideApi(replacing = mapOf(operationId to "{}"))
            }

        assertEquals("$operationId answers with no JSON body to replace", refused.message)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun bodiless(): List<String> = (StrideApiOperations.ids - SharedFixtureFiles.names.toSet()).sorted()
    }
}
