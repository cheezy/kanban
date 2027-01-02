import Foundation

/// A workflow step the app has a word for, by the name the server sends. A
/// hook is not one of them: it shows its own name, as a step from a newer
/// server does.
enum AgentStep: String, CaseIterable, Sendable {
    case explorer
    case planner
    case implementation
    case reviewer
    case reviewGate = "review_gate"

    /// The web's own word for the step.
    var label: LocalizedStringResource {
        switch self {
        case .explorer: .agentStepExploring
        case .planner: .agentStepPlanning
        case .implementation: .agentStepImplementing
        case .reviewer: .agentStepReviewing
        case .reviewGate: .agentStepReviewGate
        }
    }
}
