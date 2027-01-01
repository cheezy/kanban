import Foundation

@testable import Stride
@testable import StrideKit

/// How the server's answer holds the hook failed and agent silent switches,
/// the two it changes only when a save names them: each way they can be on or
/// off, and left out, as an older server answers.
enum NamedOnlyPair: CaseIterable, Sendable {
    case bothOn, hookOnly, silentOnly, bothOff, missing

    var hookFailed: Bool? {
        switch self {
        case .bothOn, .hookOnly: true
        case .silentOnly, .bothOff: false
        case .missing: nil
        }
    }

    var silent: Bool? {
        switch self {
        case .bothOn, .silentOnly: true
        case .hookOnly, .bothOff: false
        case .missing: nil
        }
    }

    /// The server's settings in `mode`, its nine older switches as the mode's
    /// preset sets them and these two as the case says.
    func settings(mode: NotifyMode) throws -> Components.Schemas.NotificationSettings {
        var settings = try FixtureAPI.notificationSettings()
        let updates = mode == .every
        settings.mode = .init(value2: mode.payload.rawValue)
        settings.switches = .init(
            reviewRequested: true,
            taskUnclaimed: true,
            claimExpired: true,
            afterGoalFailed: true,
            taskReviewed: updates,
            goalCompleted: updates,
            targetStatusChanged: updates,
            mentioned: updates,
            agentWaiting: updates,
            agentHookFailed: hookFailed,
            agentSilent: silent
        )
        return settings
    }
}
