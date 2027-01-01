import UserNotifications

/// What iOS holds of the person's answer to showing the app's
/// notifications. Never asked and refused are kept apart: iOS shows its
/// prompt only while it was never asked, and its settings list the app's
/// notifications only once it was.
nonisolated enum PushPermission: Sendable {
    /// iOS would still show its permission prompt.
    case neverAsked
    case allowed
    /// Only iOS Settings can change it now.
    case refused

    /// A status this version does not know counts as refused, so the app
    /// neither offers a prompt iOS may not show nor asks for a token.
    init(_ status: UNAuthorizationStatus) {
        self = switch status {
        case .notDetermined: .neverAsked
        case .authorized, .provisional, .ephemeral: .allowed
        default: .refused
        }
    }
}
