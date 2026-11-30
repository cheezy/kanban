import Foundation

/// Why the last change was not saved; the sheet shows it until closed.
enum SettingsNotice: Hashable, Sendable {
    /// The request failed or the server refused it for another reason.
    case notSaved
    /// Quiet hours would start when they end.
    case quietSameTime
    /// The server does not know the zone.
    case zoneUnknown

    var message: LocalizedStringResource {
        switch self {
        case .notSaved: .settingsNotSaved
        case .quietSameTime: .settingsQuietSameTime
        case .zoneUnknown: .settingsZoneUnknown
        }
    }
}
