import Foundation
import os
import Testing
import UserNotifications

@testable import Stride
@testable import StrideKit

/// The edge cases of the Settings row for iOS's permission: reads and asks
/// that overlap, a trip to iOS Settings, and a sign-out while iOS asks.
/// `SettingsModelTests` has what the row shows and what a tap does.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NotificationAccessTests {
    private static func isLink(_ row: NotificationAccessRow?) -> Bool {
        if case .systemSettings = row { true } else { false }
    }

    /// A router signed in after Not now, whose Sign out clears `store`. It
    /// has made no launch look of its own, so `authorizer` holds only what
    /// the test does.
    private static func router(_ authorizer: RecordingPushAuthorizing, store: any SignInStoring) -> AppRouter {
        AppRouter(
            api: nil,
            pushAuthorizer: authorizer,
            notifyPrompt: NotifyPromptState(answered: true),
            signInStore: store
        )
    }

    // MARK: What iOS holds

    @Test("an iOS status this version does not know counts as refused")
    func unknownStatus() throws {
        let unknown = try #require(UNAuthorizationStatus(rawValue: 99))

        #expect(PushPermission(unknown) == .refused)
    }

    @Test(
        "each iOS status is never asked, allowed or refused",
        arguments: [
            (UNAuthorizationStatus.notDetermined, PushPermission.neverAsked),
            (.authorized, .allowed),
            (.provisional, .allowed),
            (.ephemeral, .allowed),
            (.denied, .refused),
        ]
    )
    func statuses(status: UNAuthorizationStatus, permission: PushPermission) {
        #expect(PushPermission(status) == permission)
    }

    // MARK: Reading

    @Test("no row shows until iOS answers the first read")
    func noRowWhileReading() async {
        let gate = RequestGate()
        let authorizer = RecordingPushAuthorizing(current: .refused, answer: .refused)
        authorizer.readGate = gate
        let access = NotificationAccess(authorizer: authorizer)
        #expect(access.row == nil)
        defer { gate.open() }

        let reading = Task { await access.read() }
        await gate.untilHeld()
        #expect(access.row == nil)
        gate.open()
        await reading.value

        #expect(Self.isLink(access.row))
    }

    @Test("a turn on before the first read asks nothing")
    func turnOnBeforeReading() async {
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        let access = NotificationAccess(authorizer: authorizer)

        await access.turnOn()

        #expect(authorizer.steps.isEmpty)
        #expect(access.row == nil)
    }

    @Test("a second read follows what changed in iOS Settings", arguments: [PushPermission.allowed, .refused])
    func readAfterIOSSettings(permission: PushPermission) async {
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        let access = NotificationAccess(authorizer: authorizer)
        await access.read()
        #expect(access.row == .turnOn)

        authorizer.current = permission
        await access.read()

        #expect(Self.isLink(access.row))
        // A read asks for no token: the router does that on the way back.
        #expect(authorizer.steps == [.check, .check])
    }

    @Test("an older read never replaces a newer one")
    func olderReadDropped() async {
        let gate = RequestGate()
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        authorizer.readGate = gate
        let access = NotificationAccess(authorizer: authorizer)
        defer { gate.open() }

        let older = Task { await access.read() }
        await gate.untilHeld()
        authorizer.readGate = nil
        authorizer.current = .refused
        await access.read()
        #expect(Self.isLink(access.row))
        gate.open()
        await older.value

        #expect(Self.isLink(access.row))
    }

    @Test("a read that set out before the ask never puts Turn on back")
    func readBeforeTheAskDropped() async {
        let gate = RequestGate()
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .refused)
        let access = NotificationAccess(authorizer: authorizer)
        await access.read()
        authorizer.readGate = gate
        defer { gate.open() }

        let older = Task { await access.read() }
        await gate.untilHeld()
        await access.turnOn()
        #expect(Self.isLink(access.row))
        gate.open()
        await older.value

        #expect(Self.isLink(access.row))
    }

    @Test("a read while iOS asks leaves the answer to the ask")
    func readWhileAsking() async {
        let gate = RequestGate()
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        authorizer.askGate = gate
        let access = NotificationAccess(authorizer: authorizer)
        await access.read()
        defer { gate.open() }

        // iOS's prompt takes the app out of the front and back into it.
        let asking = Task { await access.turnOn() }
        await gate.untilHeld()
        await access.read()
        #expect(authorizer.steps == [.check, .ask])
        #expect(access.row == .turnOn)
        #expect(access.isAsking)
        gate.open()
        await asking.value

        #expect(Self.isLink(access.row))
        #expect(access.isAsking == false)
    }

    // MARK: Asking

    @Test("an ask iOS could not show keeps Turn on, which can be tried again")
    func failedAskTriesAgain() async {
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .neverAsked)
        let access = NotificationAccess(authorizer: authorizer)
        await access.read()

        await access.turnOn()
        #expect(access.row == .turnOn)
        #expect(access.isAsking == false)
        await access.turnOn()

        #expect(authorizer.steps == [.check, .ask, .ask])
    }

    // MARK: Signing out while iOS asks

    @Test("an allowance once a sign-out is on its way asks for no push token")
    func signOutWhileAsking() async {
        let gate = RequestGate()
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        authorizer.askGate = gate
        // Kept: the models hold the router weakly.
        let router = Self.router(authorizer, store: MemorySignInStore(signedIn: true))
        let model = router.settingsModel()
        await model.notificationAccess.read()
        defer { gate.open() }

        // The Keychain is cleared, and the router has not yet been told.
        let asking = Task { await model.turnOnNotifications() }
        await gate.untilHeld()
        await model.signOut()
        gate.open()
        await asking.value

        #expect(authorizer.steps == [.check, .ask, .unregister])
        #expect(Self.isLink(model.notificationAccess.row))
        withExtendedLifetime(router) {}
    }

    @Test("turning on waits while signing out")
    func turnOnWhileSigningOut() async {
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        let router = Self.router(authorizer, store: MemorySignInStore(signedIn: true))
        let model = router.settingsModel()
        await model.notificationAccess.read()
        await model.signOut()
        #expect(model.isSigningOut)
        #expect(model.canTurnOnNotifications == false)

        await model.turnOnNotifications()

        #expect(authorizer.steps == [.check, .unregister])
    }

    @Test("turning on works after a sign-out the Keychain refused")
    func turnOnAfterRefusedSignOut() async {
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        let router = Self.router(authorizer, store: RefusingSignInStore())
        let model = router.settingsModel()
        await model.notificationAccess.read()
        await model.signOut()
        #expect(model.canTurnOnNotifications)

        await model.turnOnNotifications()

        // Still signed in, so the token belongs to the same person.
        #expect(authorizer.steps == [.check, .unregister, .ask, .register])
        withExtendedLifetime(router) {}
    }

    @Test("an allowance once the session has ended asks for no push token")
    func sessionEnded() async {
        let isSignedIn = OSAllocatedUnfairLock(initialState: true)
        let authorizer = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
        let access = NotificationAccess(authorizer: authorizer, isSignedIn: { isSignedIn.withLock { $0 } })
        await access.read()
        isSignedIn.withLock { $0 = false }

        await access.turnOn()

        #expect(authorizer.steps == [.check, .ask])
    }
}
