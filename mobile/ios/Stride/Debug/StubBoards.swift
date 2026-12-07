#if DEBUG
import Foundation
import os
import StrideKit

/// A debug build that signs in through the stub and is started with
/// `-StrideStubBoards` followed by `empty` or `gone` shows the Boards tab's
/// two quieter states, which the fixtures never reach: every column empty
/// (`FixtureAPI.emptyBoardColumn`), or the first board's columns answered 404,
/// as when the person's access is removed while they look at it. Followed by
/// `goal`, a promote answers that goal G88's two tasks moved to Ready
/// (`FixtureAPI.goalPromoted`), and once one is sent the first board's
/// Backlog answers without them (`FixtureAPI.boardColumnWithoutGoal`), as the
/// server's would after a goal's promote (W3034). Followed by
/// `goal-too-large`, a promote answers 422 with `goal_ids` in its errors, as
/// the server does when the picked goals come to more than 100 tasks.
nonisolated enum StubBoards: String, CaseIterable {
    case empty
    case gone
    case goal
    case goalTooLarge = "goal-too-large"

    static let argument = "-StrideStubBoards"

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// The fixtures' replacements: the empty column, the goal's promote, or
    /// none.
    var replacements: [String: Data] {
        switch self {
        case .empty: (try? FixtureAPI.emptyBoardColumn) ?? [:]
        case .goal: (try? FixtureAPI.goalPromoted) ?? [:]
        case .gone, .goalTooLarge: [:]
        }
    }

    /// Mobile, the board the tab shows first. For `gone` every request for
    /// its columns answers 404, as on the server, so the launch's load and
    /// the tab's own, which race, both see it go; for `goal` its Backlog
    /// loses the goal's tasks once a promote was sent.
    static let mobileBoardID = 13

    /// The answer a request gets in place of the fixtures', for `arguments`:
    /// a 404 to the gone board's columns for `gone`; the Backlog without the
    /// goal's tasks once a promote was sent for `goal`; the 422 for goals
    /// too large to every promote for `goal-too-large`; otherwise none.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        switch StubBoards(arguments: arguments) {
        case .gone?:
            let notFound = Data(#"{"error": "Not Found"}"#.utf8)
            return { id, path in
                id == Operations.GetMyBoardColumn.id && path.contains("/boards/\(mobileBoardID)/") ? (404, notFound) : nil
            }
        case .goal?:
            return backlogAfterPromote()
        case .goalTooLarge?:
            let tooLarge = Data(#"{"errors": {"goal_ids": ["come to more than 100 tasks"]}}"#.utf8)
            return { id, _ in id == Operations.PromoteMyBoardTasks.id ? (422, tooLarge) : nil }
        case .empty?, nil:
            return { _, _ in nil }
        }
    }

    /// Answers the first board's Backlog without the goal's tasks from the
    /// first promote on; the promote itself takes its replacement.
    private static func backlogAfterPromote() -> @Sendable (String, String) -> (status: Int, body: Data)? {
        let column = (try? FixtureAPI.boardColumnWithoutGoal)?[Operations.GetMyBoardColumn.id]
        let promoted = OSAllocatedUnfairLock(initialState: false)
        return { id, path in
            if id == Operations.PromoteMyBoardTasks.id {
                promoted.withLock { $0 = true }
                return nil
            }
            guard
                id == Operations.GetMyBoardColumn.id,
                path.contains("/boards/\(mobileBoardID)/columns/Backlog"),
                promoted.withLock({ $0 }),
                let column
            else { return nil }

            return (200, column)
        }
    }
}
#endif
