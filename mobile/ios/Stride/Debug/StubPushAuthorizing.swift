#if DEBUG
/// iOS's permission and push token for the stub sign-in. It holds
/// `permission` until it is asked, then the answer `StubNotify` chose, at
/// once, as iOS keeps the person's answer, and hands a made-up token to
/// `register`.
@MainActor
final class StubPushAuthorizing: PushAuthorizing {
    private var current: PushPermission
    private let answer: PushPermission
    private let register: @MainActor @Sendable () -> Void

    init(permission: PushPermission, answer: PushPermission, register: @escaping @MainActor @Sendable () -> Void) {
        current = permission
        self.answer = answer
        self.register = register
    }

    /// Answers once, as iOS does: a later ask returns what it holds.
    func requestAuthorization() async -> PushPermission {
        if current == .neverAsked { current = answer }
        return current
    }

    func permission() async -> PushPermission { current }

    func registerForRemoteNotifications() { register() }

    func unregisterForRemoteNotifications() {}
}
#endif
