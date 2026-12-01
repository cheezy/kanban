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

    /// What the workspace beside the queue shows: the review picked, or,
    /// with none picked, the empty queue's message once the queue is empty
    /// and a prompt to pick one otherwise. A decided review stays picked, so
    /// its decision shows until the person goes on.
    var reviewDetail: ReviewWorkspaceDetail {
        if let taskID = reviewColumns.selection { return .review(taskID) }
        return reviews.state == .empty ? .empty : .pick
    }
}
