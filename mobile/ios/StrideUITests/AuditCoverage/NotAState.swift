import Foundation

/// A launch argument, or a stub state, that shows no screen or state of
/// its own to audit, such as a flag that only changes how the app runs or
/// `-StrideStubNotify deny`, which shows what grant does; and why.
struct NotAState: Sendable {
    let argument: String
    let reason: String
}
