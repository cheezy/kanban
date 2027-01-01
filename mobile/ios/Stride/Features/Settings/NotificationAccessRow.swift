import Foundation

/// The Settings row for iOS's notification permission.
enum NotificationAccessRow: Equatable {
    /// Turn on notifications, which has iOS ask, while it never has.
    case turnOn
    /// The link to the app's page in iOS Settings, for the sounds and banners
    /// or for a refusal the person takes back.
    case systemSettings(URL)
}
