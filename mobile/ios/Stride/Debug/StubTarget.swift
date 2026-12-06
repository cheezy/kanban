#if DEBUG
import Foundation
import StrideKit

/// The target a debug build that signs in through the stub opens on the
/// Agents tab once signed in, chosen with `-StrideStubTarget` followed by
/// `open`, `viewer`, `notFound`, `noGoals`, `slipOnly` or `archived`, so a UI
/// test reaches each of the Target screen's states without the Targets list.
/// Each opens the `getMyTarget` fixture: as it is, as a read-only viewer gets
/// it (`FixtureAPI.targetForViewer`), answered 404 as to anyone who may not
/// view it, with no goals (`FixtureAPI.targetWithNoGoals`), at risk from a
/// slipped estimate alone (`FixtureAPI.targetSlippedOnly`), or archived
/// (`FixtureAPI.targetArchived`).
nonisolated enum StubTarget: String, CaseIterable {
    case open
    case viewer
    case notFound
    case noGoals
    case slipOnly
    case archived

    static let argument = "-StrideStubTarget"

    /// The fixture's target.
    static let targetID = 3

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// The fixtures' replacements: the viewer's target, the target with no
    /// goals, the slipped one, the archived one, or none.
    var replacements: [String: Data] {
        switch self {
        case .open, .notFound:
            [:]
        case .viewer:
            (try? FixtureAPI.targetForViewer) ?? [:]
        case .noGoals:
            (try? FixtureAPI.targetWithNoGoals) ?? [:]
        case .slipOnly:
            (try? FixtureAPI.targetSlippedOnly) ?? [:]
        case .archived:
            (try? FixtureAPI.targetArchived) ?? [:]
        }
    }

    /// The answer a request gets in place of the fixtures', for `arguments`:
    /// a 404 to every request for the target for `notFound`, with the API's
    /// error body, so the screen reads it as the not-found answer; otherwise
    /// none.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        guard StubTarget(arguments: arguments) == .notFound else { return { _, _ in nil } }

        let notFound = Data(#"{"error": "Not Found"}"#.utf8)
        return { id, _ in id == Operations.GetMyTarget.id ? (404, notFound) : nil }
    }
}
#endif
