/// The event types the server sends a push for, by the `kind` it puts beside
/// `aps` (`Kanban.Push.PayloadBuilder`): the four decisions, the seven updates
/// and the quiet-hours summary. Each is the identifier of its notification
/// category.
public enum NotificationKind: String, CaseIterable, Sendable {
    case reviewRequested = "review_requested"
    case taskUnclaimed = "task_unclaimed"
    case claimExpired = "claim_expired"
    case afterGoalFailed = "after_goal_failed"
    case taskReviewed = "task_reviewed"
    case goalCompleted = "goal_completed"
    case targetStatusChanged = "target_status_changed"
    case mentioned
    case agentWaiting = "agent_waiting"
    case agentHookFailed = "agent_hook_failed"
    case agentSilent = "agent_silent"
    case quietHoursSummary = "quiet_hours_summary"
}
