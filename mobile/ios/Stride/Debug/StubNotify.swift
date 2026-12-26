#if DEBUG
import Foundation
import StrideKit

/// A debug build that signs in through the stub shows the notifications
/// prompt once signed in only when started with `-StrideStubNotify` followed
/// by `grant`, `deny` or `fail`: iOS's permission given, refused, or given
/// with the save of the choices failing. Without it the prompt counts as
/// answered, so the other UI tests never meet it. The stub's settings hold
/// no time zone, so the prompt shows the device's, which a test sets with
/// `TZ`.
nonisolated enum StubNotify: String, CaseIterable {
    case grant
    case deny
    case fail

    static let argument = "-StrideStubNotify"

    init?(arguments: [String]) {
        guard let index = arguments.firstIndex(of: Self.argument), arguments.indices.contains(index + 1) else {
            return nil
        }
        self.init(rawValue: arguments[index + 1])
    }

    var isGranted: Bool { self != .deny }

    /// The answer a request gets in place of the fixtures': the settings with
    /// no time zone, and for `fail` a 503 to every save; otherwise none.
    static func pathAnswer(arguments: [String]) -> @Sendable (String, String) -> (status: Int, body: Data)? {
        guard let stub = StubNotify(arguments: arguments) else { return { _, _ in nil } }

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

/// iOS's permission and push token for the stub sign-in: the answer
/// `StubNotify` chose, at once, and a made-up token handed to `register`.
@MainActor
struct StubPushAuthorizing: PushAuthorizing {
    let isGranted: Bool
    let register: @MainActor @Sendable () -> Void

    func requestAuthorization() async -> Bool { isGranted }

    func isAuthorized() async -> Bool { isGranted }

    func registerForRemoteNotifications() { register() }

    func unregisterForRemoteNotifications() {}
}
#endif
