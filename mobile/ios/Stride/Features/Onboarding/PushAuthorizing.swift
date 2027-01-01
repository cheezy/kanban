/// Asks iOS whether the app may show notifications, and for the device's
/// push token, which iOS hands to `StrideAppDelegate` and that hands to
/// `PushRegistration`. The app uses `SystemPushAuthorizing`; tests and the
/// stub sign-in use one of their own.
@MainActor
protocol PushAuthorizing: Sendable {
    /// Shows iOS's permission prompt when it was never asked, and returns
    /// what iOS holds after that: whether the app may alert, badge and
    /// sound. Call it only on the person's own tap. It is still
    /// `neverAsked` when iOS could not ask.
    func requestAuthorization() async -> PushPermission

    /// What iOS holds, without asking the person.
    func permission() async -> PushPermission

    /// Asks iOS for the device's push token: once notifications are allowed,
    /// at every launch, as Apple asks, and each time the app comes back to
    /// the front, since the person may have allowed them in iOS Settings.
    func registerForRemoteNotifications()

    /// Stops pushes to this device at once, for a sign-out, whatever the
    /// server still holds: iOS drops the token, so a push sent to it is
    /// never shown. The next sign-in's `registerForRemoteNotifications()`
    /// asks for a token again.
    func unregisterForRemoteNotifications()
}
