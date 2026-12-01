import Foundation
import Observation

/// The iPad review workspace (design TabletReview, W2817): one review's spec
/// beside one of its files. The spec is the review screen's own model, so its
/// decisions, its Approve with Face ID and its large-change rule are the
/// phone's; the file shown starts at the first one with a stored diff,
/// flagged first, and a file picked in the spec's list replaces it.
@MainActor
@Observable
final class ReviewWorkspaceModel {
    /// The review: its spec, its state and its decisions.
    let review: ReviewModel
    /// The file shown beside the spec, or nil while the review has none
    /// with a stored diff, or has not loaded.
    private(set) var diff: DiffModel?

    @ObservationIgnored private let makeDiff: (ReviewFileTarget) -> DiffModel
    /// The version of the spec's list the file shown was picked from.
    @ObservationIgnored private var pickedFrom: String?

    init(review: ReviewModel, makeDiff: @escaping (ReviewFileTarget) -> DiffModel) {
        self.review = review
        self.makeDiff = makeDiff
    }

    /// The first file with a stored diff, in the Files list's order, which
    /// puts flagged files first.
    var firstFile: ReviewFileTarget? {
        guard let content = review.content else { return nil }

        return content.files.lazy.compactMap(content.fileTarget(for:)).first
    }

    /// Whether the review has loaded, so its spec and file can show; until
    /// then the detail shows the review's loading, offline or gone state.
    var showsReview: Bool { review.state == .review }

    /// How the detail lays out in a column `width` wide: the spec beside the
    /// file only once the review has loaded and the column is wide enough;
    /// until then one column holds the loading, offline or gone state.
    func layout(width: Double, isAccessibilitySize: Bool) -> ReviewWorkspaceLayout {
        guard showsReview else { return .stacked }

        return ReviewWorkspaceLayout(width: width, isAccessibilitySize: isAccessibilitySize)
    }

    /// The index, in the spec's list, of the file shown, which that list
    /// marks. After a 409 the file screen takes the review's new list
    /// before the spec does, so the file is found by its path, which a new
    /// list can give another index (W2817).
    var shownFileIndex: Int? {
        guard let diff, let content = review.content, diff.target.taskID == content.taskID else { return nil }
        guard diff.target.filesVersion != content.filesVersion else { return diff.target.index }

        return content.files.first { $0.path == diff.target.path }?.index
    }

    /// The version of the review's file list, which changes when the
    /// agent's work does and so starts the files again from the first.
    var filesVersion: String? { review.content?.filesVersion }

    /// Whether the spec says Approve still asks for Face ID or Touch ID:
    /// while this device may approve and nothing is decided yet.
    var showsApprovalNote: Bool { review.approvableHere && !review.isDecided }

    /// Loads the review, then shows its first file.
    func load() async {
        await review.load()
        await showFirstFile()
    }

    /// Shows the first file once the review has one, unless a file picked
    /// from the same list shows already: a reload that brings the same
    /// files keeps the one picked, and a new list starts again from its
    /// first file. The file's own version can be newer than the list it was
    /// picked from, after a 409, so the list it was picked from decides.
    func showFirstFile() async {
        guard let first = firstFile else {
            diff = nil
            return
        }
        if let diff, diff.target.taskID == first.taskID, pickedFrom == first.filesVersion { return }

        await show(first)
    }

    /// Shows `target`, a file picked in the spec's list: in the diff shown
    /// already when it holds the same list; found by its path when the diff
    /// has taken a newer list since it was picked from the one the spec
    /// still shows, after a 409; and otherwise, a list the diff never saw,
    /// in a new diff. The list it was picked from is noted before any
    /// `await`, so a new list that arrives while the file loads keeps its own.
    func select(_ target: ReviewFileTarget) async {
        guard let diff, diff.target.taskID == target.taskID else { return await show(target) }

        if diff.target.filesVersion == target.filesVersion {
            pickedFrom = target.filesVersion
            await diff.show(index: target.index)
        } else if target.filesVersion == pickedFrom, let index = diff.target.index(of: target.path) {
            await diff.show(index: index)
        } else {
            await show(target)
        }
    }

    private func show(_ target: ReviewFileTarget) async {
        let made = makeDiff(target)
        diff = made
        pickedFrom = target.filesVersion
        await made.load()
    }
}
