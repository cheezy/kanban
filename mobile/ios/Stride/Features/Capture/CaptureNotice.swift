import Foundation

/// What the last save did: the confirmation (design 6.11), or why the task
/// was not saved.
enum CaptureNotice: Equatable, Sendable {
    /// Saved in `board`'s Backlog.
    case saved(board: String)
    /// The person can only read the board.
    case forbidden
    /// The board is no longer one the person can reach.
    case boardGone
    case noBacklog
    /// Backlog's WIP limit has no room for it.
    case backlogFull
    /// The person's plan, or the board's, does not include the Stride app.
    case planRequired
    case failed

    /// Anything but the confirmation is a problem.
    var isProblem: Bool {
        if case .saved = self { return false }
        return true
    }

    var text: LocalizedStringResource {
        switch self {
        case .saved(let board): .captureSaved(board: board)
        case .forbidden: .captureForbidden
        case .boardGone: .captureBoardGone
        case .noBacklog: .captureNoBacklog
        case .backlogFull: .captureBacklogFull
        case .planRequired: .capturePlanRequired
        case .failed: .captureFailed
        }
    }
}
