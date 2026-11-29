/// What the Targets side shows below the switch.
enum TargetsState: Equatable, Sendable {
    /// The first answer is still on its way.
    case loading
    /// Offline, with nothing saved on the device to show.
    case nothingSaved
    /// The person has no target.
    case empty
    case list
}
