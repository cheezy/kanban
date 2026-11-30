import StrideKit

/// A signed-in store whose Keychain refuses to clear, as before the first
/// unlock after a restart.
actor RefusingSignInStore: SignInStoring {
    private(set) var clearAttempts = 0

    func signedIn() -> AsyncStream<Bool> {
        AsyncStream { $0.yield(true) }
    }

    func save(_ pair: TokenPair, approvalKey: ApprovalKey) {}

    func clear() throws(AuthStoreError) {
        clearAttempts += 1
        throw .keychain(-25308)
    }
}
