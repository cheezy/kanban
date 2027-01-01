#if DEBUG
import Foundation
import StrideKit

/// A debug build that signs in through the stub shows the notifications
/// prompt once signed in only when started with `-StrideStubNotify` followed
/// by `grant`, `deny` or `fail`: iOS's permission given, refused, or given
/// with the save of the choices failing. `notnow` starts after Not now: the
/// prompt is answered, iOS was never asked, and it gives its permission once
/// Settings' Turn on notifications asks. Without the argument the prompt
/// counts as answered and iOS as refused, so the other UI tests never meet
/// either. With `grant`, `deny` and `fail` the stub's settings hold no time
/// zone, so the prompt shows the device's, which a test sets with `TZ`.
nonisolated enum StubNotify: String, CaseIterable {
    case grant
    case deny
    case fail
    case notNow = "notnow"

    static let argument = "-StrideStubNotify"

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    /// What iOS answers once it is asked.
    var answer: PushPermission { self == .deny ? .refused : .allowed }

    /// Whether the prompt shows once signed in.
    var showsPrompt: Bool { self != .notNow }

    /// The answer a request gets in place of the fixtures': the settings with
    /// no time zone while the prompt shows, and for `fail` a 503 to every
    /// save; otherwise none.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        guard let stub = StubNotify(arguments: arguments), stub.showsPrompt else { return { _, _ in nil } }

        let settings = Data(
            #"""
            {"data": {"mode": "decisions", "switches": {"review_requested": true, "task_unclaimed": true, "claim_expired": true, "after_goal_failed": true, "task_reviewed": false, "goal_completed": false, "target_status_changed": false, "mentioned": false, "agent_waiting": false}, "quiet_hours_enabled": true, "quiet_start": "22:00", "quiet_end": "07:00", "time_zone": null}}
            """#.utf8
        )
        let unavailable = Data(#"{"error": "Service Unavailable"}"#.utf8)
        return { id, _ in
            switch id {
            case Operations.GetMyNotificationSettings.id: (200, settings)
            case Operations.UpdateMyNotificationSettings.id where stub == .fail: (503, unavailable)
            default: nil
            }
        }
    }
}
#endif
