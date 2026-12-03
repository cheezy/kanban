#if DEBUG
/// The launch argument that opens the Settings sheet once a debug build that
/// signs in through the stub is signed in, so a UI test starts on Settings
/// instead of tapping the avatar or, on an iPad, the sidebar's last row
/// (W3013).
enum StubOpenSettings {
    nonisolated static let argument = "-StrideStubOpenSettings"

    /// Whether this launch asked for Settings.
    static func isRequested(in arguments: [String]) -> Bool {
        arguments.contains(argument)
    }
}
#endif
