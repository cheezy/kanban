import SwiftUI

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

    /// The app's scene moved to `phase`. Once it is in the back, no review
    /// open can be decided until it has been read again, which
    /// `cameToFront()` asks for. An inactive scene is still on screen, as
    /// under Face ID's prompt or Control Center, and changes nothing.
    func sceneChanged(to phase: ScenePhase) {
        guard phase == .background else { return }

        isInTheBack = true
        for review in openReviews { review.wentToTheBack() }
    }

    /// The reviews on the tabs' stacks, and the one whose Request changes
    /// sheet shows, which a route can have taken off its stack. Most often
    /// that one is on both, and each call on a review twice is as one.
    var openReviews: [ReviewModel] {
        screenModels.reviews + [changesPresenter.owner as? ReviewModel].compactMap { $0 }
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

    /// After the notice of a reply that was not sent opened its review: asks the
    /// review for Request changes, which takes the kept note. The person may
    /// have gone elsewhere, or have New task's draft open, before the review can
    /// take changes; then nothing opens, and the note waits for the next time
    /// they request changes there.
    ///
    /// A review that no longer waits, whichever notification opened it, takes
    /// no note, so the one kept for it goes.
    func openKeptNote(of route: Route, at destination: RouteDestination) {
        guard case .review(let target, let source) = route, source != .link else { return }
        guard case .screen(.review(let taskID), let tab) = destination else {
            keptNotes?.remove(taskID: target.taskID)
            return
        }
        guard source == .notice else { return }

        let isShown: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }

            return !isShellSheetOpen && !isReviewCovered(taskID, on: tab)
        }
        guard isShown() else { return }

        reviewModel(for: taskID, on: tab).askForRequestChanges(while: isShown)
    }

    /// Closes the Request changes sheet for another screen. A note that came
    /// from a notification is kept again, with what the person changed in it:
    /// it was theirs before the sheet opened. After a sign-out it is not, since
    /// no sign-in owns it.
    func closeChangesSheet() {
        if let unsent = changesSheet?.unsentReply { keptNotes?.putBack(unsent) }
        changesPresenter.sheet = nil
    }

    /// What the workspace beside the queue shows: the review picked, or,
    /// with none picked, the empty queue's message once the queue is empty
    /// and a prompt to pick one otherwise. A review decided here stays
    /// picked, with its decision and Next, until the queue's answer is empty
    /// and no screen covers it: then the workspace drops it
    /// (`closeDecidedReviewIfQueueEmpty()`), so the empty queue's message
    /// shows without Next.
    var reviewDetail: ReviewWorkspaceDetail {
        if let taskID = reviewColumns.selection { return .review(taskID) }
        return reviews.state == .empty ? .empty : .pick
    }

    /// The review the workspace beside the queue closes: the one picked,
    /// with no screen pushed over it, once the queue is empty and it was
    /// decided on this device (approved or changes requested; a review
    /// decided elsewhere ends in a conflict, which is not a decision here);
    /// nil otherwise. The workspace watches it, so popping a file screen off
    /// the review, or a fold into the sidebar, closes it too.
    var closableDecidedReview: Int? {
        let columns = reviewColumns
        guard reviews.state == .empty, let taskID = columns.selection, columns.detailPath.isEmpty,
              screenModels.keptReview(taskID, on: .review)?.isDecided == true else { return nil }
        return taskID
    }

    /// Drops the review `closableDecidedReview` names from the Review tab's
    /// stack, so the workspace shows the empty queue's message without Next,
    /// and a review that arrives later asks to be picked rather than bringing
    /// the decided one back. Only the workspace beside the queue calls it:
    /// the phone's review screen, on the same stack, keeps its toast and Next.
    func closeDecidedReviewIfQueueEmpty() {
        guard let taskID = closableDecidedReview else { return }
        replaceReview(taskID, with: nil, on: .review)
    }
}
