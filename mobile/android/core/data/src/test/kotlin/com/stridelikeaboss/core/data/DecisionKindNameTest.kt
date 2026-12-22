package com.stridelikeaboss.core.data

import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** The API's name for each kind of decision. */
@RunWith(Parameterized::class)
class DecisionKindNameTest(private val name: String, private val detail: DecisionDetail) {
    @Test
    fun `a detail names its API kind`() {
        assertEquals(name, detail.kind)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun kinds(): List<Array<Any>> = listOf(
            arrayOf("review", DecisionDetail.Review(emptyList(), null)),
            arrayOf("released", DecisionDetail.Released(null)),
            arrayOf("claim_expired", DecisionDetail.ClaimExpired(null, null)),
            arrayOf("hook_failed", DecisionDetail.HookFailed(null, null)),
            arrayOf("ready_empty", DecisionDetail.ReadyEmpty(0, 0))
        )
    }
}
