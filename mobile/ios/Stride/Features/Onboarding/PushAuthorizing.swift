/// Asks iOS whether the app may show notifications, and for the device's
/// push token, which iOS hands to `StrideAppDelegate` and that hands to
/// `PushRegistration`. The app uses `SystemPushAuthorizing`; tests and the
/// stub sign-in use one that answers at once.
@MainActor
protocol PushAuthorizing {
    /// Shows iOS's permission prompt the first time, and returns the answer
    /// it keeps after that: whether the app may alert, badge and sound.
    func requestAuthorization() async -> Bool

    /// Whether the person has let the app show notifications, without asking.
    func isAuthorized() async -> Bool

    /// Asks iOS for the device's push token, at every launch, as Apple asks.
    func registerForRemoteNotifications()
}
