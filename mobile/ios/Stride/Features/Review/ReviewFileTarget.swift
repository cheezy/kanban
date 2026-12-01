/// One file of a review to open on the file screen, with the review's file
/// list so the screen can page through the others, and the version of that
/// list, which the file's index points into.
struct ReviewFileTarget: Hashable, Sendable {
    let taskID: Int
    /// The file's index in the stored diffs.
    let index: Int
    let filesVersion: String
    /// The review's files, flagged first, as its Files section lists them.
    let files: [ReviewFileRow]

    /// The path of the file at `index`, which names it across versions of
    /// the list: a new list can give the same file another index.
    var path: String? { files.first { $0.index == index }?.path }

    /// The index of the file at `path` in this list, or nil when the list
    /// has no such file or no stored diff for it.
    func index(of path: String?) -> Int? {
        guard let path else { return nil }

        return files.first { $0.path == path }?.index
    }
}
