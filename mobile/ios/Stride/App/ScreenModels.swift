/// The models of the review and file screens on the tabs' stacks, kept by
/// their tab and route while the route is on that tab's stack.
///
/// A change between the tab bar and the sidebar builds every screen again:
/// folding or unfolding an iPhone Duo, turning an iPad in a narrow window,
/// or a split view. A model made again for the new screen would lose a
/// review's Request changes draft and the file a diff screen paged to, so the
/// screen keeps the model it had (W2972). A route that leaves its stack drops
/// its model, so opening the screen again starts afresh.
@MainActor
struct ScreenModels {
    private struct Key: Hashable {
        /// A route's screen, or the iPad review workspace built on the same
        /// route, which keeps a model of its own beside the review screen's.
        enum Kind: Hashable {
            case screen
            case workspace
        }

        let tab: AppTab
        let route: AppRoute
        var kind = Kind.screen
    }

    private var models: [Key: AnyObject] = [:]

    /// The review screen's model for `taskID` on `tab`, made by `make` the
    /// first time, and kept only while the review is on the tab's stack in
    /// `paths`.
    mutating func review(_ taskID: Int, on tab: AppTab, in paths: TabPaths, make: () -> ReviewModel) -> ReviewModel {
        model(for: Key(tab: tab, route: .review(taskID)), in: paths, make: make)
    }

    /// The review screen's model kept for `taskID` on `tab`, or nil when
    /// none is kept; it never makes one.
    func keptReview(_ taskID: Int, on tab: AppTab) -> ReviewModel? {
        models[Key(tab: tab, route: .review(taskID))] as? ReviewModel
    }

    /// Every review's model kept, on any tab.
    var reviews: [ReviewModel] { models.values.compactMap { $0 as? ReviewModel } }

    /// The file screen's model for `target` on `tab`, made by `make` the
    /// first time, and kept only while the file is on the tab's stack in
    /// `paths`. It is kept by the file the screen was opened on, though it
    /// pages to others.
    mutating func file(_ target: ReviewFileTarget, on tab: AppTab, in paths: TabPaths, make: () -> DiffModel) -> DiffModel {
        model(for: Key(tab: tab, route: .reviewFile(target)), in: paths, make: make)
    }

    /// The iPad review workspace's model for `taskID`, made by `make` the
    /// first time, and kept only while the review is selected on the Review
    /// tab's stack in `paths`, so turning the iPad keeps the file it shows.
    mutating func workspace(_ taskID: Int, in paths: TabPaths, make: () -> ReviewWorkspaceModel) -> ReviewWorkspaceModel {
        model(for: Key(tab: .review, route: .review(taskID), kind: .workspace), in: paths, make: make)
    }

    /// Drops the models whose routes are no longer on their tab's stack.
    mutating func keep(_ paths: TabPaths) {
        models = models.filter { key, _ in paths[key.tab].contains(key.route) }
    }

    /// The number of models kept, for the tests.
    var count: Int { models.count }

    /// A model asked for while its route is off the stack is made but not
    /// kept: nothing would drop it, since `keep(_:)` runs only when a stack
    /// changes.
    private mutating func model<Model: AnyObject>(for key: Key, in paths: TabPaths, make: () -> Model) -> Model {
        if let kept = models[key] as? Model { return kept }
        let made = make()
        if paths[key.tab].contains(key.route) { models[key] = made }
        return made
    }
}
