import os

/// The sign-in a test's device has, which the test changes at any moment, a
/// request on its way included, or makes unreadable, as the Keychain is before
/// the first unlock after a restart.
final class SignInIDBox: Sendable {
    private let state: OSAllocatedUnfairLock<Result<String?, any Error>>

    init(_ id: String?) {
        state = OSAllocatedUnfairLock(initialState: .success(id))
    }

    /// Another sign-in, or nil for nobody signed in.
    func become(_ id: String?) {
        state.withLock { $0 = .success(id) }
    }

    /// Every read throws `error` from now on.
    func refuse(with error: any Error) {
        state.withLock { $0 = .failure(error) }
    }

    func read() throws -> String? {
        try state.withLock { $0 }.get()
    }
}
