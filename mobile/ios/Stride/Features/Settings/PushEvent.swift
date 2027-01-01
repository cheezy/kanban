import Foundation

/// The eleven events that can push (design 7.9): four decisions, then seven
/// updates, named as the server's switches are.
enum PushEvent: String, CaseIterable, Hashable, Sendable {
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

    /// What holds up an agent, which Decisions only turns on.
    static let decisions: [Self] = [.reviewRequested, .taskUnclaimed, .claimExpired, .afterGoalFailed]
    /// The rest, which Every event adds: news, and a followed agent that waits
    /// for its user, fails a hook or goes silent.
    static let updates: [Self] = [
        .taskReviewed,
        .goalCompleted,
        .targetStatusChanged,
        .mentioned,
        .agentWaiting,
        .agentHookFailed,
        .agentSilent,
    ]

    var isDecision: Bool { Self.decisions.contains(self) }

    var title: LocalizedStringResource {
        switch self {
        case .reviewRequested: .settingsEventReviewRequested
        case .taskUnclaimed: .settingsEventTaskUnclaimed
        case .claimExpired: .settingsEventClaimExpired
        case .afterGoalFailed: .settingsEventAfterGoalFailed
        case .taskReviewed: .settingsEventTaskReviewed
        case .goalCompleted: .settingsEventGoalCompleted
        case .targetStatusChanged: .settingsEventTargetStatusChanged
        case .mentioned: .settingsEventMentioned
        case .agentWaiting: .settingsEventAgentWaiting
        case .agentHookFailed: .settingsEventAgentHookFailed
        case .agentSilent: .settingsEventAgentSilent
        }
    }

    var detail: LocalizedStringResource {
        switch self {
        case .reviewRequested: .settingsEventReviewRequestedDetail
        case .taskUnclaimed: .settingsEventTaskUnclaimedDetail
        case .claimExpired: .settingsEventClaimExpiredDetail
        case .afterGoalFailed: .settingsEventAfterGoalFailedDetail
        case .taskReviewed: .settingsEventTaskReviewedDetail
        case .goalCompleted: .settingsEventGoalCompletedDetail
        case .targetStatusChanged: .settingsEventTargetStatusChangedDetail
        case .mentioned: .settingsEventMentionedDetail
        case .agentWaiting: .settingsEventAgentWaitingDetail
        case .agentHookFailed: .settingsEventAgentHookFailedDetail
        case .agentSilent: .settingsEventAgentSilentDetail
        }
    }

    /// The dot before the name: the decisions' colours from the artboard,
    /// and the updates' from the status each one reports, with `st-ready` for
    /// a mention and a waiting agent, which report none, `st-blocked` for an
    /// agent's failed hook as for a goal's, and `ink-2` for an agent that
    /// went silent.
    var dot: ColorToken {
        switch self {
        case .reviewRequested, .taskReviewed: .stReview
        case .taskUnclaimed, .mentioned, .agentWaiting: .stReady
        case .claimExpired, .targetStatusChanged: .stDoing
        case .afterGoalFailed, .agentHookFailed: .stBlocked
        case .goalCompleted: .stDone
        case .agentSilent: .ink2
        }
    }
}
