import Foundation
import SwiftUI
import Testing

@testable import Stride
@testable import StrideKit

/// The Settings sheet, its time zone list and the notifications prompt.
extension ScreenCase {
    static let settings: [ScreenCase] = [
        ScreenCase("Settings", "settings", pad: .column(640), inGerman: true) {
            await settingsScreen(ScreenFixtures.api) { $0.state == .settings }
        },
        ScreenCase("Settings", "every event", pad: .column(640), inGerman: true) {
            let server = SettingsFixtureServer(try NamedOnlyPair.bothOn.settings(mode: .every))
            return await settingsScreen(FixtureAPI(answering: { server.answer($0) }).client) {
                $0.state == .settings && $0.isChosen(.every) && $0.switches[.agentSilent]
            }
        },
        ScreenCase("Settings", "never asked for notifications", pad: .column(640), inGerman: true) {
            let neverAsked = RecordingPushAuthorizing(current: .neverAsked, answer: .allowed)
            return await settingsScreen(ScreenFixtures.api, authorizer: neverAsked) {
                $0.state == .settings && $0.notificationAccess.row == .turnOn
            }
        },
        ScreenCase("Settings", "loading") {
            await settingsScreen(ScreenFixtures.held(), loads: false) { $0.state == .loading }
        },
        ScreenCase("Settings", "failed") {
            await settingsScreen(ScreenFixtures.unreachable(Operations.GetMyNotificationSettings.id)) { $0.state == .failed }
        },
        ScreenCase("Settings", "plan required") {
            let refusal = StubSettings.pathAnswer(arguments: [StubSettings.argument, StubSettings.plan.rawValue])
            return await settingsScreen(FixtureAPI(answeringPath: refusal).client) { $0.state == .planRequired }
        },
        ScreenCase("Settings", "nothing saved") {
            let nothing = ScreenFixtures.unreachable(Operations.GetMyNotificationSettings.id, Operations.GetMe.id)
            return await settingsScreen(nothing, offline: true) { $0.state == .nothingSaved }
        },
    ]

    static let timeZone: [ScreenCase] = [
        ScreenCase("Time zone", "list", pad: .fills, inGerman: true) {
            ScreenSubject.fixed(TimeZonePicker(selected: "Europe/London", search: TimeZoneSearch(), choose: { _ in }))
        },
    ]

    static let notifyPrompt: [ScreenCase] = [
        ScreenCase("Notifications prompt", "prompt", pad: .column(640), inGerman: true) {
            let london = TimeZone(identifier: "Europe/London") ?? .gmt
            let model = NotifyPromptModel(
                api: ScreenFixtures.api,
                authorizer: nil,
                state: NotifyPromptState(),
                deviceZone: london
            )
            await model.load()

            // A stored zone shows the settings were read, not only that the
            // prompt can be answered, which is true before any load.
            return ScreenSubject(NotifyPromptView(model: model)) {
                model.storedZone != nil && model.canAnswer && model.saveFailed == false
            }
        },
    ]

    /// The Settings sheet. An offline device says so only through the
    /// model's own watch, so an offline screen waits for it. With no
    /// `authorizer` iOS's permission shows as the link to its Settings.
    @MainActor
    private static func settingsScreen(
        _ api: any StrideAPI,
        authorizer: RecordingPushAuthorizing? = nil,
        offline: Bool = false,
        loads: Bool = true,
        holds: @escaping @MainActor (SettingsModel) -> Bool
    ) async -> ScreenSubject {
        let signOut = DeviceSignOut(api: nil, push: nil, authorizer: nil, cache: nil, store: MemorySignInStore())
        let london = TimeZone(identifier: "Europe/London") ?? .gmt
        let connectivity = offline ? Connectivity.offline : ScreenFixtures.online
        let model = SettingsModel(
            api: api,
            connectivity: connectivity,
            signOut: signOut,
            notificationAccess: NotificationAccess(authorizer: authorizer),
            deviceZone: london
        )
        if loads { await model.load() }
        await model.notificationAccess.read()
        if offline {
            let watching = Task { await model.observe() }
            await waitUntil { model.isOnline == false }
            watching.cancel()
        }

        return ScreenSubject(SettingsView(model: model)) { holds(model) }
    }
}
