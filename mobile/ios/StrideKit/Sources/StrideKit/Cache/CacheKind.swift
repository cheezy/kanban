import Foundation

/// What the cache keeps, where, and how many of each.
enum CacheKind: String, Sendable, CaseIterable {
    /// The decisions list, which the widget reads for its count.
    case decisions
    /// The review queue, from the Review tab.
    case reviewQueue = "review-queue"
    /// The reviews opened, the last `Cache.openedLimit` of them.
    case review
    /// A review's file with its highlighted diff, kept as long as its review is.
    case reviewFile = "review-file"
    /// The read-only tasks opened, the last `Cache.openedLimit` of them.
    case task
    /// The Boards tab's board list, with each board's column counts.
    case boards
    /// The first page of each board column read, the last
    /// `Cache.openedLimit` of them.
    case boardColumn = "board-column"
    /// The Agents tab's roster and the open goals its agents work on.
    case agents
    /// The Targets list on the Agents tab, with each target's status.
    case targets
    /// The targets opened, the last `Cache.openedLimit` of them.
    case target
    /// The goals opened, the last `Cache.openedLimit` of them.
    case goal
    /// The first page of the Goals list on the Agents tab, one entry for
    /// each of its three filters.
    case goals
    /// The Settings sheet's notification settings and the person's own
    /// details, one entry of each.
    case settings

    /// How many entries of the kind are kept, or nil when the kind has a fixed
    /// number of entries (one, or one per filter) or goes with its parent.
    var limit: Int? {
        switch self {
        case .review, .task, .boardColumn, .target, .goal: Cache.openedLimit
        case .decisions, .reviewQueue, .reviewFile, .boards, .agents, .targets, .goals, .settings: nil
        }
    }

    var store: CacheStore {
        switch self {
        case .decisions: .afterFirstUnlock
        case .reviewQueue, .review, .reviewFile, .task, .boards, .boardColumn, .agents, .targets, .target, .goal, .goals,
            .settings:
            .whileUnlocked
        }
    }
}
