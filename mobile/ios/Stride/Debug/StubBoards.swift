#if DEBUG
import Foundation
import StrideKit

/// A debug build that signs in through the stub and is started with
/// `-StrideStubBoards` followed by `empty` or `gone` shows the Boards tab's
/// two quieter states, which the fixtures never reach: every column empty
/// (`FixtureAPI.emptyBoardColumn`), or the first board's columns answered 404,
/// as when the person's access is removed while they look at it.
nonisolated enum StubBoards: String, CaseIterable {
    case empty
    case gone

    static let argument = "-StrideStubBoards"

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// The fixtures' replacements: the empty column, or none.
    var replacements: [String: Data] {
        self == .empty ? (try? FixtureAPI.emptyBoardColumn) ?? [:] : [:]
    }

    /// The board whose columns answer 404 for `gone`: Mobile, the board the
    /// tab shows first. Every request for it fails, as on the server, so the
    /// launch's load and the tab's own, which race, both see it go.
    static let goneBoardID = 13

    /// The answer a request gets in place of the fixtures', for `arguments`:
    /// a 404 to the gone board's columns for `gone`; otherwise none.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        guard StubBoards(arguments: arguments) == .gone else { return { _, _ in nil } }

        let notFound = Data(#"{"error": "Not Found"}"#.utf8)
        return { id, path in
            id == Operations.GetMyBoardColumn.id && path.contains("/boards/\(goneBoardID)/") ? (404, notFound) : nil
        }
    }
}
#endif
