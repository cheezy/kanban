extension DiffModel {
    /// The shortcuts of the file screen pushed over a review, as on a phone,
    /// in a compact window or for a review opened outside the iPad's
    /// workspace: F shows the next file while
    /// the review has another to page to, and J, K, A and R, which belong to
    /// the review under it, are off. A covered screen hands back none, so
    /// the one on top of the shown tab gives the menu its shortcuts, and a
    /// sheet over the app turns F off.
    func shortcuts(keys: ReviewFileKeys) -> ReviewShortcuts? {
        guard !keys.isCovered else { return nil }

        let taskID = target.taskID
        return ReviewShortcuts(
            owner: ObjectIdentifier(self),
            taskID: taskID,
            neighbours: ReviewNeighbours(of: taskID, in: [taskID]),
            canPage: canPage,
            canApprove: false,
            canRequestChanges: false,
            isBlocked: keys.isShellSheetOpen
        ) { [weak self] _ in
            // F is the only one on, and `run` performs only one that is.
            Task { await self?.showNext() }
        }
    }
}
