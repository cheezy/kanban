import Foundation

/// Why an agent on an at-risk target's goal is stalled, as the web's at-risk
/// explainer says it: stuck holds an active task past the stuck threshold,
/// dormant has done nothing past the dormancy threshold.
enum StallReason: String, Sendable {
    case stuck
    case dormant

    var label: LocalizedStringResource {
        switch self {
        case .stuck: .agentStuck
        case .dormant: .agentDormant
        }
    }

    /// The chip's colours, as the web's explainer draws them.
    var tone: StatusTone {
        switch self {
        case .stuck: .blocked
        case .dormant: .review
        }
    }
}
