import Foundation

/// What the Goal screen shows.
enum GoalScreenState: Equatable, Sendable {
    /// The first answer is still on its way.
    case loading
    /// Offline, with nothing saved on the device to show.
    case nothingSaved
    /// The server answers 404: the goal is gone (archived or deleted), or the
    /// person can no longer see its board. No detail shows, cached or not.
    case gone
    case goal
}
