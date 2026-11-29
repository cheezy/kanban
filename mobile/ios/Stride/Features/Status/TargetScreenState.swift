import Foundation

/// What the Target screen shows.
enum TargetScreenState: Equatable, Sendable {
    /// The first answer is still on its way.
    case loading
    /// Offline, with nothing saved on the device to show.
    case nothingSaved
    /// The server answers 404: the person does not own the target, or no
    /// longer does, or it is gone. No detail shows, cached or not.
    case notOwner
    case target
}
