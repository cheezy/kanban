import Foundation

/// The eight events that can push (design 7.9): four decisions, then four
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

    /// What holds up an agent, which Decisions only turns on.
    static let decisions: [Self] = [.reviewRequested, .taskUnclaimed, .claimExpired, .afterGoalFailed]
    /// What only tells the person something, which Every event adds.
    static let updates: [Self] = [.taskReviewed, .goalCompleted, .targetStatusChanged, .mentioned]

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
        }
    }

    /// The dot before the name: the decisions' colours from the artboard,
    /// and the updates' from the status each one reports.
    var dot: ColorToken {
        switch self {
        case .reviewRequested, .taskReviewed: .stReview
        case .taskUnclaimed, .mentioned: .stReady
        case .claimExpired, .targetStatusChanged: .stDoing
        case .afterGoalFailed: .stBlocked
        case .goalCompleted: .stDone
        }
    }
}
