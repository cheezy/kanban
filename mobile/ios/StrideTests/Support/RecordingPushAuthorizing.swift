import Foundation

@testable import Stride
@testable import StrideKit

/// iOS's permission and push token for a test: holds `current` until it is
/// asked and the person's `answer` after, records each step in order, and
/// hands a made-up token to `push` when the token is asked for, as iOS does
/// through the app delegate. A gate holds an ask or a read until the test
/// opens it.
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

    /// What iOS holds; a test changes it as iOS Settings would.
    var current: PushPermission
    /// Holds each ask, as iOS's prompt does until the person answers.
    var askGate: RequestGate?
    /// Holds each read, which then answers what iOS held as it set out.
    var readGate: RequestGate?
    private let answer: PushPermission
    private let push: PushRegistration?
    private(set) var steps: [Step] = []
    /// Each token handed over, to wait for.
    private(set) var registrations: [Task<Bool, Never>] = []

    init(current: PushPermission, answer: PushPermission, push: PushRegistration? = nil) {
        self.current = current
        self.answer = answer
        self.push = push
    }

    /// iOS holding its answer already, allowed or refused.
    convenience init(isGranted: Bool, push: PushRegistration? = nil) {
        let held: PushPermission = isGranted ? .allowed : .refused
        self.init(current: held, answer: held, push: push)
    }

    func requestAuthorization() async -> PushPermission {
        steps.append(.ask)
        await askGate?.wait()
        if current == .neverAsked { current = answer }
        return current
    }

    func permission() async -> PushPermission {
        steps.append(.check)
        let held = current
        await readGate?.wait()
        return held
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
