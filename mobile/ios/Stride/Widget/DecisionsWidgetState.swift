/// What the widget can show.
enum DecisionsWidgetState: Hashable, Sendable {
    /// The decisions the app last cached.
    case decisions
    /// No device sign-in is stored.
    case signedOut
    /// Signed in, but the app has cached no decisions yet.
    case notLoaded
    /// The sign-in or the cache cannot be read yet, as before the first
    /// unlock after a restart, so the widget shows only its title.
    case unavailable
}
