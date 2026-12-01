/// What the review `taskID`'s screen needs from the router for J and K: its
/// neighbours in the queue, whether a sheet shows over the app or the review
/// is out of sight, and the move itself. Two are equal when their state is:
/// the router hands a new `move` on every pass of the shell, which would
/// otherwise draw the review again each time.
struct ReviewQueueKeys: Equatable {
    let taskID: Int
    let neighbours: ReviewNeighbours
    let isShellSheetOpen: Bool
    /// The review is out of sight: a screen is pushed over it, as a file of
    /// it on a phone, or it is on a tab that is not shown.
    let isCovered: Bool
    let move: (ReviewShortcut) -> Void

    static func == (lhs: ReviewQueueKeys, rhs: ReviewQueueKeys) -> Bool {
        lhs.taskID == rhs.taskID
            && lhs.neighbours == rhs.neighbours
            && lhs.isShellSheetOpen == rhs.isShellSheetOpen
            && lhs.isCovered == rhs.isCovered
    }

    /// No queue to step through, for previews.
    static var unqueued: ReviewQueueKeys {
        ReviewQueueKeys(taskID: 0, neighbours: ReviewNeighbours(of: 0, in: [0]), isShellSheetOpen: false, isCovered: false) { _ in }
    }
}
