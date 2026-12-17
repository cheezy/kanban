package com.stridelikeaboss.core.designsystem.component

import androidx.annotation.StringRes
import com.stridelikeaboss.core.designsystem.R

/** Where a target stands, as a [StatusPill] says it. */
public enum class TargetStatus(@param:StringRes public val label: Int, public val tone: StatusTone) {
    OnTrack(R.string.target_status_on_track, StatusTone.Ready),
    AtRisk(R.string.target_status_at_risk, StatusTone.Doing),
    Missed(R.string.target_status_missed, StatusTone.Blocked),
    Complete(R.string.target_status_complete, StatusTone.Done);

    public companion object {
        /** The API's target status, or null for a value this app does not know, which a screen names as unknown. */
        public fun fromApi(status: String?): TargetStatus? = when (status) {
            "on_track" -> OnTrack
            "at_risk" -> AtRisk
            "missed" -> Missed
            "complete" -> Complete
            else -> null
        }
    }
}
