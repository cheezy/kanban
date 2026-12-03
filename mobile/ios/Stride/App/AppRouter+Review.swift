extension AppRouter {
    /// The Review tab's stack as the iPad's review workspace. Setting it
    /// writes the stack back, so a phone and an iPad share one selection.
    var reviewColumns: ReviewColumns {
        get { ReviewColumns(path: paths[.review]) }
        set { paths[.review] = newValue.path }
    }

    /// Shows a review picked in the queue, in place of what was open: on a
    /// phone it is pushed over the queue, and on an iPad it fills the
    /// workspace beside it.
    func selectReview(_ taskID: Int) {
        paths[.review] = [.review(taskID)]
    }

    /// The reviews before and after `taskID` in the queue, for J and K.
    func reviewNeighbours(of taskID: Int) -> ReviewNeighbours {
        ReviewNeighbours(of: taskID, in: reviews.rows.compactMap(\.taskID))
    }

    /// Shows the review J (`.next`) or K (`.previous`) reaches from
    /// `taskID` in its place at the top of `tab`'s stack, which is the
    /// review shown on a phone and the one picked in the iPad's workspace.
    /// Nothing moves at the queue's ends, while another screen, as one of
    /// the review's files, covers it, or while another tab is shown.
    func moveReview(from taskID: Int, _ shortcut: ReviewShortcut, on tab: AppTab) {
        guard !isReviewCovered(taskID, on: tab), let target = reviewNeighbours(of: taskID).target(shortcut) else { return }

        var path = paths[tab]
        path.removeLast()
        path.append(.review(target))
        paths[tab] = path
    }

    /// J and K for the review `taskID` on `tab`. A sheet over the whole
    /// app, as New task or Settings, turns the shortcuts off; a screen
    /// pushed over the review or another tab shown takes them away.
    func reviewQueueKeys(for taskID: Int, on tab: AppTab) -> ReviewQueueKeys {
        ReviewQueueKeys(
            taskID: taskID,
            neighbours: reviewNeighbours(of: taskID),
            isShellSheetOpen: isShellSheetOpen,
            isCovered: isReviewCovered(taskID, on: tab)
        ) { [weak self] shortcut in
            self?.moveReview(from: taskID, shortcut, on: tab)
        }
    }

    /// F for the file screen `target` pushed on `tab`: a sheet over
    /// the whole app turns it off, and a screen pushed over the file or
    /// another tab shown takes it away.
    func reviewFileKeys(for target: ReviewFileTarget, on tab: AppTab) -> ReviewFileKeys {
        ReviewFileKeys(isShellSheetOpen: isShellSheetOpen, isCovered: isCovered(.reviewFile(target), on: tab))
    }

    /// Whether a sheet covers the whole app: a corner button's, a review's
    /// Request changes sheet, which a route can leave sending over another
    /// review, whose R would otherwise replace it, or a Now card's reply,
    /// which a route can leave sending the same way (W2974 review).
    private var isShellSheetOpen: Bool {
        sheet != nil || changesSheet != nil || nowActions.sheet != nil
    }

    /// Whether the review `taskID` is out of sight.
    private func isReviewCovered(_ taskID: Int, on tab: AppTab) -> Bool {
        isCovered(.review(taskID), on: tab)
    }

    /// Whether `route` is out of sight: on a tab that is not shown, whose
    /// stack a phone's tab bar keeps alive, or not the top of `tab`'s stack.
    private func isCovered(_ route: AppRoute, on tab: AppTab) -> Bool {
        selectedTab != tab || paths[tab].last != route
    }

    /// What the workspace beside the queue shows: the review picked, or,
    /// with none picked, the empty queue's message once the queue is empty
    /// and a prompt to pick one otherwise. A decided review stays picked, so
    /// its decision shows until the person goes on.
    var reviewDetail: ReviewWorkspaceDetail {
        if let taskID = reviewColumns.selection { return .review(taskID) }
        return reviews.state == .empty ? .empty : .pick
    }
}
