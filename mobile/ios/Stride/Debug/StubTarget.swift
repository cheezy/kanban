#if DEBUG
import Foundation
import StrideKit

/// The target a debug build that signs in through the stub opens on the
/// Agents tab once signed in, chosen with `-StrideStubTarget` followed by
/// `open`, `notOwner`, `noGoals` or `slipOnly`, so a UI test reaches each of
/// the Target screen's states without the Targets list. Each opens the
/// `getMyTarget` fixture: as it is, answered 404 as to anyone but the owner,
/// with no goals (`FixtureAPI.targetWithNoGoals`), or at risk from a slipped
/// estimate alone (`FixtureAPI.targetSlippedOnly`).
nonisolated enum StubTarget: String {
    case open
    case notOwner
    case noGoals
    case slipOnly

    static let argument = "-StrideStubTarget"

    /// The fixture's target.
    static let targetID = 3

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// The fixtures' replacements: the target with no goals, the slipped
    /// one, or none.
    var replacements: [String: Data] {
        switch self {
        case .open, .notOwner:
            [:]
        case .noGoals:
            (try? FixtureAPI.targetWithNoGoals) ?? [:]
        case .slipOnly:
            (try? FixtureAPI.targetSlippedOnly) ?? [:]
        }
    }

    /// The answer a request gets in place of the fixtures', for `arguments`:
    /// a 404 to every request for the target for `notOwner`, with the API's
    /// error body, so the screen reads it as the owner-only answer; otherwise
    /// none.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        guard StubTarget(arguments: arguments) == .notOwner else { return { _, _ in nil } }

        let notFound = Data(#"{"error": "Not Found"}"#.utf8)
        return { id, _ in id == Operations.GetMyTarget.id ? (404, notFound) : nil }
    }
}
#endif
