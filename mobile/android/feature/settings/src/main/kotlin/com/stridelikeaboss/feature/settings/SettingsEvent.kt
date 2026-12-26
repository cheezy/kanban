package com.stridelikeaboss.feature.settings

import androidx.annotation.StringRes
import androidx.compose.ui.graphics.Color
import com.stridelikeaboss.core.data.PushEvent
import com.stridelikeaboss.core.data.PushSettings
import com.stridelikeaboss.core.designsystem.R as DesignR
import com.stridelikeaboss.core.designsystem.StrideColors
import com.stridelikeaboss.core.designsystem.component.StatusTone

/** One event's switch: its words, its dot and whether it is on. */
internal data class SettingsEvent(
    val event: PushEvent,
    @StringRes val title: Int,
    @StringRes val detail: Int,
    /** The status its dot is coloured by; null for a mention, which is no status and takes the accent. */
    val tone: StatusTone?,
    val on: Boolean
) {
    fun dot(colors: StrideColors): Color = tone?.ink(colors) ?: colors.strideOrange

    companion object {
        /** The board's order of the events that are [decisions], or of the updates; none before settings show. */
        fun all(settings: PushSettings?, decisions: Boolean): List<SettingsEvent> = settings?.let { shown ->
            PushEvent.entries.filter { event -> event.isDecision == decisions }.map { event -> of(event, shown) }
        }.orEmpty()

        private fun of(event: PushEvent, settings: PushSettings): SettingsEvent {
            val on = event in settings.on
            return when (event) {
                PushEvent.REVIEW_REQUESTED -> SettingsEvent(
                    event,
                    DesignR.string.settings_event_review_requested,
                    DesignR.string.settings_event_review_requested_detail,
                    StatusTone.Review,
                    on
                )

                PushEvent.TASK_RELEASED -> SettingsEvent(
                    event,
                    DesignR.string.settings_event_task_unclaimed,
                    DesignR.string.settings_event_task_unclaimed_detail,
                    StatusTone.Ready,
                    on
                )

                PushEvent.CLAIM_EXPIRED -> SettingsEvent(
                    event,
                    DesignR.string.settings_event_claim_expired,
                    DesignR.string.settings_event_claim_expired_detail,
                    StatusTone.Doing,
                    on
                )

                PushEvent.GOAL_HOOK_FAILED -> SettingsEvent(
                    event,
                    DesignR.string.settings_event_after_goal_failed,
                    DesignR.string.settings_event_after_goal_failed_detail,
                    StatusTone.Blocked,
                    on
                )

                PushEvent.REVIEW_RECORDED -> SettingsEvent(
                    event,
                    DesignR.string.settings_event_task_reviewed,
                    DesignR.string.settings_event_task_reviewed_detail,
                    StatusTone.Done,
                    on
                )

                PushEvent.GOAL_COMPLETED -> SettingsEvent(
                    event,
                    DesignR.string.settings_event_goal_completed,
                    DesignR.string.settings_event_goal_completed_detail,
                    StatusTone.Done,
                    on
                )

                PushEvent.TARGET_STATUS_CHANGED -> SettingsEvent(
                    event,
                    DesignR.string.settings_event_target_status_changed,
                    DesignR.string.settings_event_target_status_changed_detail,
                    StatusTone.Doing,
                    on
                )

                PushEvent.MENTIONED -> SettingsEvent(
                    event,
                    DesignR.string.settings_event_mentioned,
                    DesignR.string.settings_event_mentioned_detail,
                    tone = null,
                    on = on
                )

                PushEvent.AGENT_WAITING -> SettingsEvent(
                    event,
                    DesignR.string.settings_event_agent_waiting,
                    DesignR.string.settings_event_agent_waiting_detail,
                    StatusTone.Ready,
                    on
                )
            }
        }
    }
}
