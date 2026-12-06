#if DEBUG
import Foundation
import StrideKit

/// A debug build that signs in through the stub and is started with
/// `-StrideStubSettings` followed by `fail`, `offline`, `cached` or `plan`
/// shows the Settings sheet's states the fixtures never reach: every read of
/// the settings failing, the device offline with nothing saved, the device
/// offline with the settings it read, as a cached copy shows them, or a plan
/// without the app's notification settings.
nonisolated enum StubSettings: String, CaseIterable {
    case fail
    case offline
    case cached
    case plan

    static let argument = "-StrideStubSettings"

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// Whether `arguments` start the device offline.
    static func isOffline(arguments: [String]) -> Bool {
        [.offline, .cached].contains(StubSettings(arguments: arguments))
    }

    /// The operations that fail as if the device were offline: the
    /// settings and the person, for `offline`, so nothing is saved and
    /// nothing reaches the sheet; otherwise none.
    static func unreachable(arguments: [String]) -> Set<String> {
        guard StubSettings(arguments: arguments) == .offline else { return [] }

        return [Operations.GetMyNotificationSettings.id, Operations.GetMe.id]
    }

    /// The answer every settings read gets for `arguments`: a 500 for
    /// `fail`, a plan refusal for `plan`; otherwise none.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        let answer: (status: Int, body: Data)? = switch StubSettings(arguments: arguments) {
        case .fail: (500, Data(#"{"error": "Internal Server Error"}"#.utf8))
        case .plan:
            (403, Data(#"{"error": "plan_required", "feature": "mobile_app", "message": "Upgrade to use the app."}"#.utf8))
        case .offline, .cached, nil: nil
        }
        guard let answer else { return { _, _ in nil } }

        return { id, _ in id == Operations.GetMyNotificationSettings.id ? answer : nil }
    }
}
#endif
