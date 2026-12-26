package com.stridelikeaboss.core.push

import android.app.NotificationManager
import com.stridelikeaboss.core.designsystem.R as DesignR

/** The two headings Android's settings list the channels under, as the design's section 7.9 sorts the events. */
internal enum class NotificationGroup(val id: String, val title: Int, val importance: Int) {
    DECISIONS("decisions", DesignR.string.settings_decisions, NotificationManager.IMPORTANCE_HIGH),
    UPDATES("updates", DesignR.string.settings_updates, NotificationManager.IMPORTANCE_DEFAULT)
}

/**
 * What a push is about. [push] is the server's `kind` and the id of the
 * event's channel, so it never changes once released: Android keeps a mute
 * under it. `notification_kinds_test.exs` holds the kinds to the server's.
 */
public enum class NotificationKind(
    internal val push: String,
    internal val title: Int,
    internal val detail: Int,
    internal val group: NotificationGroup,
    internal val action: Int = DesignR.string.notify_action_open
) {
    REVIEW_REQUESTED(
        "review_requested",
        DesignR.string.settings_event_review_requested,
        DesignR.string.settings_event_review_requested_detail,
        NotificationGroup.DECISIONS,
        DesignR.string.notify_action_open_review
    ),
    TASK_UNCLAIMED(
        "task_unclaimed",
        DesignR.string.settings_event_task_unclaimed,
        DesignR.string.settings_event_task_unclaimed_detail,
        NotificationGroup.DECISIONS
    ),
    CLAIM_EXPIRED(
        "claim_expired",
        DesignR.string.settings_event_claim_expired,
        DesignR.string.settings_event_claim_expired_detail,
        NotificationGroup.DECISIONS
    ),
    AFTER_GOAL_FAILED(
        "after_goal_failed",
        DesignR.string.settings_event_after_goal_failed,
        DesignR.string.settings_event_after_goal_failed_detail,
        NotificationGroup.DECISIONS
    ),
    QUIET_HOURS_SUMMARY(
        "quiet_hours_summary",
        DesignR.string.notify_quiet_hours,
        DesignR.string.notify_quiet_hours_held,
        NotificationGroup.DECISIONS
    ),
    TASK_REVIEWED(
        "task_reviewed",
        DesignR.string.settings_event_task_reviewed,
        DesignR.string.settings_event_task_reviewed_detail,
        NotificationGroup.UPDATES
    ),
    GOAL_COMPLETED(
        "goal_completed",
        DesignR.string.settings_event_goal_completed,
        DesignR.string.settings_event_goal_completed_detail,
        NotificationGroup.UPDATES
    ),
    TARGET_STATUS_CHANGED(
        "target_status_changed",
        DesignR.string.settings_event_target_status_changed,
        DesignR.string.settings_event_target_status_changed_detail,
        NotificationGroup.UPDATES
    ),
    MENTIONED(
        "mentioned",
        DesignR.string.settings_event_mentioned,
        DesignR.string.settings_event_mentioned_detail,
        NotificationGroup.UPDATES
    ),
    AGENT_WAITING(
        "agent_waiting",
        DesignR.string.settings_event_agent_waiting,
        DesignR.string.settings_event_agent_waiting_detail,
        NotificationGroup.UPDATES
    );

    public companion object {
        /** The kind the server names [push], or null for one this app does not know. */
        public fun ofPush(push: String): NotificationKind? = entries.find { entry -> entry.push == push }
    }
}
