import Foundation

/// A pill under a goal card's progress bar, which says its state in words
/// as well as in its colour.
enum GoalCardPill: Hashable, Sendable {
    /// Tasks in Review, which wait on the reader.
    case waitingOnYou(Int)
    /// Tasks in Doing.
    case inProgress(Int)
    /// The goal's `after_goal` hook failed.
    case hookFailed

    var label: LocalizedStringResource {
        switch self {
        case .waitingOnYou(let count): .goalWaitingOnYou(count: count)
        case .inProgress(let count): .progressInProgress(count: count)
        case .hookFailed: .goalHookFailed
        }
    }

    var tone: StatusTone {
        switch self {
        case .waitingOnYou: .review
        case .inProgress: .doing
        case .hookFailed: .blocked
        }
    }
}

extension GoalCardContent {
    /// The pills the card shows, in the design's order: what waits on the
    /// reader, what is in progress, then a failed hook. A count of none
    /// shows no pill.
    var pills: [GoalCardPill] {
        [
            waitingOnYou > 0 ? .waitingOnYou(waitingOnYou) : nil,
            progress.doing > 0 ? .inProgress(progress.doing) : nil,
            hookFailed ? .hookFailed : nil,
        ].compactMap { $0 }
    }
}
