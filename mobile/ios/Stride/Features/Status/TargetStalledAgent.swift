import StrideKit

/// A stalled agent on one of an at-risk target's goals: its name and why it
/// is stalled, stuck before dormant as the server sends them.
struct TargetStalledAgent: Hashable, Sendable {
    let name: String
    /// The reasons this version knows; one it does not is left out.
    let reasons: [StallReason]

    init(_ agent: Components.Schemas.MeTargetStalledAgent) {
        name = agent.name
        reasons = agent.reasons.compactMap { reason in
            (reason.value1?.rawValue ?? reason.value2).flatMap(StallReason.init(rawValue:))
        }
    }
}
