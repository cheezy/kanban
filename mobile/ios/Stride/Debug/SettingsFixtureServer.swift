#if DEBUG
import Foundation
import os
import StrideKit

/// Stands in for the server's notification settings in a debug build and the
/// tests: it starts from the `getMyNotificationSettings` fixture, takes each
/// `PUT` as the server does (a new mode sets its preset first, apart from
/// the two switches the server changes only when they are named, and the
/// switches sent with it then win) and answers both operations with what it
/// holds, so a change reads back as saved. The fixture leaves those two out,
/// as an older server does, so they are absent until a `PUT` names them. The
/// fixtures alone answer a `PUT` with other settings.
nonisolated final class SettingsFixtureServer: Sendable {
    /// The switches a mode leaves as they were unless the `PUT` names them
    /// (`Kanban.Notifications.PushSettingsStore`).
    private static let onlyWhenNamed: Set<PushEvent> = [.agentHookFailed, .agentSilent]

    private let settings: OSAllocatedUnfairLock<Components.Schemas.NotificationSettings>

    init(_ settings: Components.Schemas.NotificationSettings) {
        self.settings = OSAllocatedUnfairLock(initialState: settings)
    }

    /// Starts from the fixture, with its zone left out when `zone` is false.
    convenience init(zone: Bool = true) throws {
        var settings = try FixtureAPI.notificationSettings()
        if zone == false { settings.timeZone = nil }
        self.init(settings)
    }

    var current: Components.Schemas.NotificationSettings {
        settings.withLock { $0 }
    }

    /// Takes a `PUT`'s body; any other operation changes nothing.
    func receive(_ operationID: String, body: Data?) {
        guard
            operationID == Operations.UpdateMyNotificationSettings.id,
            let body,
            let update = try? JSONDecoder().decode(Components.Schemas.NotificationSettingsUpdate.self, from: body)
        else { return }

        settings.withLock { Self.apply(update, to: &$0) }
    }

    /// The body of a read or a `PUT`: the settings it holds.
    func answer(_ operationID: String) -> Data? {
        guard
            operationID == Operations.GetMyNotificationSettings.id
                || operationID == Operations.UpdateMyNotificationSettings.id
        else { return nil }

        return try? JSONEncoder().encode(Components.Schemas.NotificationSettingsResponse(data: current))
    }

    private static func apply(
        _ update: Components.Schemas.NotificationSettingsUpdate,
        to settings: inout Components.Schemas.NotificationSettings
    ) {
        if let mode = update.mode, mode.rawValue != (settings.mode.value1?.rawValue ?? settings.mode.value2) {
            settings.mode = .init(value2: mode.rawValue)
            let every = mode == .every
            for event in PushEvent.allCases where onlyWhenNamed.contains(event) == false {
                set(event.rawValue, to: event.isDecision || every, in: &settings.switches)
            }
        }
        for (name, isOn) in update.switches?.additionalProperties ?? [:] {
            set(name, to: isOn, in: &settings.switches)
        }
        if let enabled = update.quietHoursEnabled { settings.quietHoursEnabled = enabled }
        if let start = update.quietStart { settings.quietStart = String(start.prefix(5)) }
        if let end = update.quietEnd { settings.quietEnd = String(end.prefix(5)) }
        if let zone = update.timeZone { settings.timeZone = zone }
    }

    private static func set(_ name: String, to isOn: Bool, in switches: inout Components.Schemas.PushSwitches) {
        switch PushEvent(rawValue: name) {
        case .reviewRequested: switches.reviewRequested = isOn
        case .taskUnclaimed: switches.taskUnclaimed = isOn
        case .claimExpired: switches.claimExpired = isOn
        case .afterGoalFailed: switches.afterGoalFailed = isOn
        case .taskReviewed: switches.taskReviewed = isOn
        case .goalCompleted: switches.goalCompleted = isOn
        case .targetStatusChanged: switches.targetStatusChanged = isOn
        case .mentioned: switches.mentioned = isOn
        case .agentWaiting: switches.agentWaiting = isOn
        case .agentHookFailed: switches.agentHookFailed = isOn
        case .agentSilent: switches.agentSilent = isOn
        case nil: break
        }
    }
}
#endif
