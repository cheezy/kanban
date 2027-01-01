import Foundation
import StrideKit

/// One change the person made on the Settings sheet, shown at once and sent
/// in turn.
enum SettingsChange: Hashable, Sendable {
    case mode(NotifyMode)
    case event(PushEvent, isOn: Bool)
    case quietHours(isOn: Bool)
    case quietStart(ClockTime)
    case quietEnd(ClockTime)
    case timeZone(String)

    /// `values` with the change made. Choosing a mode sets every switch to
    /// its preset, as the server does with the request `update` builds.
    func applied(to values: SettingsValues) -> SettingsValues {
        var changed = values
        switch self {
        case .mode(let mode):
            changed.mode = mode
            changed.switches = mode.preset
        case .event(let event, let isOn):
            changed.switches[event] = isOn
        case .quietHours(let isOn):
            changed.quietHoursEnabled = isOn
        case .quietStart(let time):
            changed.quietStart = time
        case .quietEnd(let time):
            changed.quietEnd = time
        case .timeZone(let zone):
            changed.timeZone = zone
        }
        return changed
    }

    /// The request that makes the change on the server, which holds
    /// `stored`. A mode goes with every switch of its preset, since the
    /// server changes none when the mode is the stored one, and never the
    /// hook failed and agent silent ones by a mode alone (`NotifyMode`).
    /// Turning quiet hours on while the server holds no zone sends
    /// `deviceZone`, as the server refuses quiet hours without one.
    func update(from stored: SettingsValues, deviceZone: TimeZone) -> Components.Schemas.NotificationSettingsUpdate {
        switch self {
        case .mode(let mode):
            return .init(mode: mode.payload, switches: mode.preset.payload)
        case .event(let event, let isOn):
            return .init(switches: .init(additionalProperties: [event.rawValue: isOn]))
        case .quietHours(let isOn):
            let zone = isOn && stored.timeZone == nil ? deviceZone.identifier : nil
            return .init(quietHoursEnabled: isOn, timeZone: zone)
        case .quietStart(let time):
            return .init(quietStart: time.server)
        case .quietEnd(let time):
            return .init(quietEnd: time.server)
        case .timeZone(let zone):
            return .init(timeZone: zone)
        }
    }
}
