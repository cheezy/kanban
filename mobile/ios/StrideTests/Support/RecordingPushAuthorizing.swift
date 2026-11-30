import Foundation

@testable import Stride
@testable import StrideKit

/// iOS's permission and push token for a test: answers `isGranted` at once,
/// records each step in order, and hands a made-up token to `push` when the
/// token is asked for, as iOS does through the app delegate.
@MainActor
final class RecordingPushAuthorizing: PushAuthorizing {
    enum Step: Equatable {
        case ask
        case check
        case register
        case unregister
    }

    /// A made-up token, never a real one.
    static let token = Data([0xC0, 0xFF, 0xEE, 0x01])

    private let isGranted: Bool
    private let push: PushRegistration?
    private(set) var steps: [Step] = []
    /// Each token handed over, to wait for.
    private(set) var registrations: [Task<Bool, Never>] = []

    init(isGranted: Bool, push: PushRegistration? = nil) {
        self.isGranted = isGranted
        self.push = push
    }

    func requestAuthorization() async -> Bool {
        steps.append(.ask)
        return isGranted
    }

    func isAuthorized() async -> Bool {
        steps.append(.check)
        return isGranted
    }

    func registerForRemoteNotifications() {
        steps.append(.register)
        guard let push else { return }

        registrations.append(Task { await push.register(token: Self.token) })
    }

    func unregisterForRemoteNotifications() {
        steps.append(.unregister)
    }
}
