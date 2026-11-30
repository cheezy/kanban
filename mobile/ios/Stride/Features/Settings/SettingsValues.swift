import Foundation
import StrideKit

/// The person's push settings as the Settings sheet shows them.
struct SettingsValues: Hashable, Sendable {
    /// The last preset chosen, which only set the switches.
    var mode: NotifyMode
    var switches: PushSwitchSet
    var quietHoursEnabled: Bool
    var quietStart: ClockTime
    var quietEnd: ClockTime
    /// The zone quiet hours follow, nil while the server holds none.
    var timeZone: String?

    init(
        mode: NotifyMode,
        switches: PushSwitchSet,
        quietHoursEnabled: Bool,
        quietStart: ClockTime,
        quietEnd: ClockTime,
        timeZone: String?
    ) {
        self.mode = mode
        self.switches = switches
        self.quietHoursEnabled = quietHoursEnabled
        self.quietStart = quietStart
        self.quietEnd = quietEnd
        self.timeZone = timeZone
    }

    /// The server's settings; a time it sent in another form reads as the
    /// server's default.
    init(_ server: Components.Schemas.NotificationSettings) {
        self.init(
            mode: NotifyMode(stored: server.mode.value1?.rawValue ?? server.mode.value2 ?? ""),
            switches: PushSwitchSet(server.switches),
            quietHoursEnabled: server.quietHoursEnabled,
            quietStart: ClockTime(server: server.quietStart) ?? ClockTime(hour: 22, minute: 0),
            quietEnd: ClockTime(server: server.quietEnd) ?? ClockTime(hour: 7, minute: 0),
            timeZone: server.timeZone
        )
    }

    /// The preset the switches match, or nil when they follow neither, which
    /// the sheet shows as Custom.
    var matchingMode: NotifyMode? { NotifyMode(matching: switches) }
}
