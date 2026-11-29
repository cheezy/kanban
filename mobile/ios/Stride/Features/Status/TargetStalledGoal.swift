import StrideKit

/// A goal of an at-risk target that a stalled agent is active on, named with
/// its agents, as the web's at-risk explainer lists it.
struct TargetStalledGoal: Identifiable, Hashable, Sendable {
    let id: Int
    let identifier: String
    let title: String
    let agents: [TargetStalledAgent]

    init(_ goal: Components.Schemas.MeTargetStalledGoal) {
        id = goal.id
        identifier = goal.identifier
        title = goal.title
        agents = goal.agents.map(TargetStalledAgent.init)
    }

    /// "G88 · Ship the Stride app", the goal as the box names it.
    var heading: String { "\(identifier) · \(title)" }
}
