import Foundation

/// The three sides of the Agents tab, which the switch at its top picks
/// between: the agents and the goals they work on now, the targets and every
/// goal.
enum AgentsSide: String, CaseIterable, Identifiable, Sendable {
    case agents
    case targets
    case goals

    var id: Self { self }

    var label: LocalizedStringResource {
        switch self {
        case .agents: .agentsSideAgents
        case .targets: .agentsSideTargets
        case .goals: .agentsSideGoals
        }
    }
}
