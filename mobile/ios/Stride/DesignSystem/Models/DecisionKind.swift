import Foundation

/// Why a decision card asks for the reader.
enum DecisionKind: String, CaseIterable, Sendable {
    case review
    case released
    case claimExpired = "claim_expired"
    case hookFailed = "hook_failed"
    case readyEmpty = "ready_empty"

    var label: LocalizedStringResource {
        switch self {
        case .review: .decisionKindReview
        case .released: .decisionKindReleased
        case .claimExpired: .decisionKindClaimExpired
        case .hookFailed: .decisionKindHookFailed
        case .readyEmpty: .decisionKindReadyEmpty
        }
    }

    /// Whether the kind is one of Now's problems: a task an agent let go of,
    /// a claim that ran out, or a goal hook that failed.
    var isProblem: Bool {
        switch self {
        case .released, .claimExpired, .hookFailed: true
        case .review, .readyEmpty: false
        }
    }

    /// The kind's dot.
    var color: ColorToken {
        switch self {
        case .review: .stReview
        case .released, .claimExpired: .stDoing
        case .hookFailed: .stBlocked
        case .readyEmpty: .stReady
        }
    }
}
