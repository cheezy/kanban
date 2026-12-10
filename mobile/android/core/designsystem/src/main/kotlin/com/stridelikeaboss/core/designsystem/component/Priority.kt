package com.stridelikeaboss.core.designsystem.component

import androidx.annotation.StringRes
import androidx.compose.ui.graphics.Color
import com.stridelikeaboss.core.designsystem.R
import com.stridelikeaboss.core.designsystem.StrideColors

/** A task's priority, as a [PriorityDot] shows it. */
public enum class Priority(@param:StringRes internal val label: Int) {
    Low(R.string.priority_low),
    Medium(R.string.priority_medium),
    High(R.string.priority_high),
    Critical(R.string.priority_critical);

    internal fun color(colors: StrideColors): Color = when (this) {
        Low -> colors.priLow
        Medium -> colors.priMedium
        High -> colors.priHigh
        Critical -> colors.priCritical
    }

    public companion object {
        /** The API's priority, or null for none or a value this app does not know, which shows no dot. */
        public fun fromApi(priority: String?): Priority? = when (priority) {
            "low" -> Low
            "medium" -> Medium
            "high" -> High
            "critical" -> Critical
            else -> null
        }
    }
}
