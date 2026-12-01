/// The Review tab's stack, read as the iPad's review workspace (design
/// TabletReview, W2817). The phone pushes each route of `paths[.review]` in
/// turn; beside a sidebar the first review is the one the workspace shows
/// beside the queue, and anything opened from it is pushed in the detail
/// column, so a change of width keeps the review that was picked.
struct ReviewColumns: Equatable, Sendable {
    /// The task whose review the workspace shows, or nil while none is
    /// picked.
    private(set) var selection: Int?

    /// The screens pushed in the detail column after the workspace.
    var detailPath: [AppRoute]

    /// Reads `path`, the Review tab's stack. Only a review is picked in the
    /// queue, so a stack that starts with anything else has no selection and
    /// shows all of it in the detail column.
    init(path: [AppRoute]) {
        if case .review(let taskID) = path.first {
            selection = taskID
            detailPath = Array(path.dropFirst())
        } else {
            selection = nil
            detailPath = path
        }
    }

    /// The Review tab's stack these columns show.
    var path: [AppRoute] {
        (selection.map { [.review($0)] } ?? []) + detailPath
    }
}
