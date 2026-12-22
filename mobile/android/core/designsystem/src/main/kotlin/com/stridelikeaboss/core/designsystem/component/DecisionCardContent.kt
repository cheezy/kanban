package com.stridelikeaboss.core.designsystem.component

import androidx.annotation.StringRes
import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideColors
import java.time.Duration

/**
 * What a [DecisionCard] shows. The title, identifier, issue and agent name are
 * the server's text, shown as sent. [waited] is how long the decision has
 * waited, which the screen works out from its own clock; a negative one reads
 * as none.
 */
@Immutable
public data class DecisionCardContent(
    val kind: DecisionKind,
    val identifier: String,
    val title: String,
    val priority: Priority? = null,
    val holdsUp: Int = 0,
    val agent: AgentAvatarContent? = null,
    val issue: String? = null,
    val verdicts: List<Verdict> = emptyList(),
    val waited: Duration? = null
) {
    /** The count the "holds up" pill shows, or null when the decision holds up nothing. */
    internal val holdsUpPill: Int?
        get() = holdsUp.takeIf { it > 0 }
}

/**
 * Why a decision waits on the person: the kind line at the top of a
 * [DecisionCard] and in a row of the home screen widget. A problem is a kind
 * Now's Problems filter and the widget's problem count hold.
 */
public enum class DecisionKind(@param:StringRes public val label: Int, public val isProblem: Boolean) {
    Review(R.string.decision_kind_review, isProblem = false),
    Released(R.string.decision_kind_released, isProblem = true),
    ClaimExpired(R.string.decision_kind_claim_expired, isProblem = true),
    HookFailed(R.string.decision_kind_hook_failed, isProblem = true),
    ReadyEmpty(R.string.decision_kind_ready_empty, isProblem = false);

    /** The colour of the kind's dot and line, in the theme [colors] is of. */
    public fun color(colors: StrideColors): Color = when (this) {
        Review -> colors.stReview
        Released -> colors.stReady
        ClaimExpired -> colors.stDoing
        HookFailed -> colors.stBlocked
        ReadyEmpty -> colors.stBacklog
    }

    public companion object {
        /** The API's decision kind, or null for a kind this app does not know, which a screen leaves out. */
        public fun fromApi(kind: String?): DecisionKind? = when (kind) {
            "review" -> Review
            "released" -> Released
            "claim_expired" -> ClaimExpired
            "hook_failed" -> HookFailed
            "ready_empty" -> ReadyEmpty
            else -> null
        }
    }
}
