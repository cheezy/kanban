/// Whether the device is signed in, for the widget, which needs to know only
/// that and must never hold the token pair.
public protocol SignInChecking: Sendable {
    /// True while a token pair is stored. Throws when the Keychain refuses the
    /// read, as it does before the device is first unlocked after a restart,
    /// so a caller can tell "unknown" from "signed out".
    func isSignedIn() async throws(AuthStoreError) -> Bool
}

extension AuthStore: SignInChecking {
    /// Asks the Keychain whether the item is there, never for the pair itself.
    public func isSignedIn() throws(AuthStoreError) -> Bool {
        try pairExists()
    }
}
