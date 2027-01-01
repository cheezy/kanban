import StrideKit

/// A signed-in store that runs a step of the test's before it keeps a new
/// sign-in or clears the one it has, for what can happen meanwhile.
struct InterruptedSignInStore: SignInStoring {
    var whileSaving: @Sendable () async -> Void = {}
    var whileClearing: @Sendable () async -> Void = {}

    func signedIn() -> AsyncStream<Bool> {
        AsyncStream { $0.yield(true) }
    }

    func save(_ pair: TokenPair, approvalKey: ApprovalKey) async {
        await whileSaving()
    }

    func clear() async {
        await whileClearing()
    }
}
