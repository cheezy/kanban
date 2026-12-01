extension ReviewModel {
    /// This review's shortcuts on the review screen, which lists its files
    /// as rows rather than paging them, so F is off.
    func shortcuts(keys: ReviewQueueKeys, approve: @escaping () -> Void) -> ReviewShortcuts? {
        shortcuts(keys: keys, canPage: false, approve: approve) {}
    }

    /// This review's shortcuts: J and K through the queue (`keys`), F to the
    /// next file while there is one to page to (`canPage`, `nextFile`), A
    /// through the screen's own `approve`, so Face ID or Touch ID still
    /// signs it, and R to Request changes. All are off while Request
    /// changes or a sheet over the app is open. A review another screen or
    /// tab hides hands the menu none, so a review left on another tab never
    /// stands in for the one shown.
    func shortcuts(
        keys: ReviewQueueKeys,
        canPage: Bool,
        approve: @escaping () -> Void,
        nextFile: @escaping () -> Void
    ) -> ReviewShortcuts? {
        guard !keys.isCovered else { return nil }

        return ReviewShortcuts(
            owner: ObjectIdentifier(self),
            taskID: keys.taskID,
            neighbours: keys.neighbours,
            canPage: canPage,
            canApprove: canApprove,
            canRequestChanges: canRequestChanges,
            isBlocked: changesSheet != nil || keys.isShellSheetOpen
        ) { [weak self] shortcut in
            switch shortcut {
            case .next, .previous: keys.move(shortcut)
            case .nextFile: nextFile()
            case .approve: approve()
            case .requestChanges: self?.openRequestChanges()
            }
        }
    }
}
