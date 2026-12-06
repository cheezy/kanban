#if DEBUG
import Foundation
import StrideKit

/// The read-only task a debug build that signs in through the stub opens on
/// the Boards tab once signed in, chosen with `-StrideStubOpenTask` followed
/// by `top`, `comments`, `decided`, `archived`, `bare` or `gone`, so a test
/// opens each state straight away. Each opens the `getMyTask` fixture: at its
/// top, scrolled to its comments, saying its review was already decided as a
/// review push does, archived with older comments on the web
/// (`FixtureAPI.archivedTask`), with a long description and every other
/// section empty (`FixtureAPI.bareTask`), or answered 404.
enum StubOpenTask: String, CaseIterable {
    case top
    case comments
    case decided
    case archived
    case bare
    case gone

    nonisolated static let argument = "-StrideStubOpenTask"

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// The fixture's task, on its board.
    var target: TaskTarget {
        TaskTarget(taskID: 4812, boardID: 55, opensAtComments: self == .comments, alreadyDecided: self == .decided)
    }

    /// The fixtures' replacements: the archived or the bare task, a 404's
    /// body, or none.
    var replacements: [String: Data] {
        switch self {
        case .top, .comments, .decided:
            [:]
        case .archived:
            (try? FixtureAPI.archivedTask) ?? [:]
        case .bare:
            (try? FixtureAPI.bareTask) ?? [:]
        case .gone:
            [Operations.GetMyTask.id: Data(#"{"error": "Not Found"}"#.utf8)]
        }
    }

    /// The status each replaced operation answers with.
    var statuses: [String: Int] {
        self == .gone ? [Operations.GetMyTask.id: 404] : [:]
    }
}
#endif
