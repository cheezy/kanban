import Foundation

/// What the Settings sheet shows below the person's name.
enum SettingsScreenState: Hashable, Sendable {
    case loading
    case settings
    /// The settings could not be read, and none are saved: Try again.
    case failed
    /// Offline, and no settings are saved on this device.
    case nothingSaved
    /// The plan does not include the app's notification settings.
    case planRequired
}
