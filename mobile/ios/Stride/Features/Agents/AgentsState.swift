/// What the Agents side shows below its switch.
enum AgentsState: Equatable, Sendable {
    /// The first answer is still on its way.
    case loading
    /// Offline, with nothing saved on the device to show.
    case nothingSaved
    /// No agent and no open goal.
    case empty
    case roster
}
