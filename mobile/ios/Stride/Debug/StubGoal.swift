#if DEBUG
import Foundation
import os
import StrideKit

/// The goal a debug build that signs in through the stub opens on the
/// Agents tab once signed in, chosen with `-StrideStubGoal` followed by
/// `open`, `empty`, `gone` or `rug`, so a UI test reaches each of the Goal
/// screen's states without the screens that lead to it. `open` has a task in
/// every column (`FixtureAPI.goalWithEveryColumn`), `empty` has none
/// (`FixtureAPI.goalWithNoTasks`), `gone` answers 404 to every request for
/// the goal, and `rug` shows the goal first and answers 404 after it, as when
/// the goal is archived while its screen is open.
nonisolated enum StubGoal: String, CaseIterable {
    case open
    case empty
    case gone
    case rug

    static let argument = "-StrideStubGoal"

    /// The fixture's goal.
    static let goalID = 4790

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// The fixtures' replacements: the goal with no tasks, or the one with a
    /// task in every column.
    var replacements: [String: Data] {
        switch self {
        case .empty:
            (try? FixtureAPI.goalWithNoTasks) ?? [:]
        case .open, .gone, .rug:
            (try? FixtureAPI.goalWithEveryColumn) ?? [:]
        }
    }

    /// The answer a request for the goal gets in place of the fixtures', for
    /// `arguments`: a 404 with the API's error body to every request for
    /// `gone`, and to every request after the first for `rug`; otherwise
    /// none.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        let stub = StubGoal(arguments: arguments)
        guard stub == .gone || stub == .rug else { return { _, _ in nil } }

        let notFound = Data(#"{"error": "Not Found"}"#.utf8)
        let answered = OSAllocatedUnfairLock(initialState: stub == .gone)
        return { id, _ in
            guard id == Operations.GetMyGoal.id else { return nil }

            let goneNow = answered.withLock { wasAnswered in
                defer { wasAnswered = true }
                return wasAnswered
            }
            return goneNow ? (404, notFound) : nil
        }
    }
}
#endif
