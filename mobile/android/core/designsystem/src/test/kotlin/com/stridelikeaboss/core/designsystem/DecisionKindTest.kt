package com.stridelikeaboss.core.designsystem

import androidx.compose.ui.graphics.Color
import com.stridelikeaboss.core.designsystem.component.DecisionKind
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/** The label, colour and problem flag of a decision's kind, which Now and the widget share. */
@RunWith(Parameterized::class)
class DecisionKindTest(
    private val kind: DecisionKind,
    private val label: Int,
    private val color: (StrideColors) -> Color,
    private val problem: Boolean
) {
    @Test
    fun `the kind has its label`() {
        assertEquals(label, kind.label)
    }

    @Test
    fun `the kind has its status colour in both themes`() {
        assertEquals(
            listOf(color(StrideDayNight.day), color(StrideDayNight.night)),
            listOf(kind.color(StrideDayNight.day), kind.color(StrideDayNight.night))
        )
    }

    @Test
    fun `the kind is a problem or not`() {
        assertEquals(problem, kind.isProblem)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun kinds(): List<Array<Any>> = listOf(
            row(DecisionKind.Review, R.string.decision_kind_review, StrideColors::stReview, false),
            row(DecisionKind.Released, R.string.decision_kind_released, StrideColors::stReady, true),
            row(DecisionKind.ClaimExpired, R.string.decision_kind_claim_expired, StrideColors::stDoing, true),
            row(DecisionKind.HookFailed, R.string.decision_kind_hook_failed, StrideColors::stBlocked, true),
            row(DecisionKind.ReadyEmpty, R.string.decision_kind_ready_empty, StrideColors::stBacklog, false)
        )

        private fun row(kind: DecisionKind, label: Int, color: (StrideColors) -> Color, problem: Boolean): Array<Any> =
            arrayOf(kind, label, color, problem)
    }
}
