import Foundation

/// What the read-only task screen shows.
enum TaskScreenState: Equatable, Sendable {
    /// The first answer is still on its way.
    case loading
    /// Offline, with nothing saved on the device to show.
    case nothingSaved
    /// The server has no such task on the person's boards (a 404).
    case gone
    case task
}
