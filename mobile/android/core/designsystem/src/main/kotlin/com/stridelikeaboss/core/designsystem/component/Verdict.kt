package com.stridelikeaboss.core.designsystem.component

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideColors

/** A reviewer's verdict on one section of a task, as a [VerdictPill] shows it. */
@Immutable
public data class Verdict(val section: VerdictSection, val state: VerdictState)

/** The task sections a reviewer gives a verdict on, by their short names. */
public enum class VerdictSection(@param:StringRes internal val label: Int) {
    AcceptanceCriteria(R.string.verdict_section_acceptance_criteria),
    TestingStrategy(R.string.verdict_section_testing_strategy),
    Patterns(R.string.verdict_section_patterns),
    Pitfalls(R.string.verdict_section_pitfalls),
    SecurityConsiderations(R.string.verdict_section_security_considerations)
}

/**
 * Whether a section passed. The API sends `passed`, `failed`, `not_assessed`
 * or nothing; anything it does not send as passed or failed is not assessed,
 * so a new value never reads as a pass.
 */
public enum class VerdictState(@param:StringRes internal val reading: Int) {
    Passed(R.string.verdict_passed),
    Failed(R.string.verdict_failed),
    NotAssessed(R.string.verdict_not_assessed);

    internal fun ink(colors: StrideColors): Color = when (this) {
        Passed -> colors.stDone
        Failed -> colors.stBlocked
        NotAssessed -> colors.ink3
    }

    internal fun fill(colors: StrideColors): Color = when (this) {
        Passed -> colors.stDoneSoft
        Failed -> colors.stBlockedSoft
        NotAssessed -> colors.surface2
    }

    public companion object {
        public fun fromApi(status: String?): VerdictState = when (status) {
            "passed" -> Passed
            "failed" -> Failed
            else -> NotAssessed
        }
    }
}
