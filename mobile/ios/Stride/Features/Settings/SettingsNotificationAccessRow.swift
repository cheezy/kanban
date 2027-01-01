import SwiftUI

/// The row for iOS's own permission: Turn on notifications while iOS was
/// never asked, and the link to iOS Settings once it holds an answer, as the
/// model says.
struct SettingsNotificationAccessRow: View {
    let row: NotificationAccessRow
    let canTurnOn: Bool
    let turnOn: () async -> Void

    var body: some View {
        switch row {
        case .turnOn:
            SettingsActionRow(title: .notifyTurnOn, identifier: "settings-turn-on") {
                Task { await turnOn() }
            }
            .disabled(!canTurnOn)
        case .systemSettings(let url):
            SettingsLinkRow(title: .settingsSystemSounds, url: url, identifier: "settings-system-sounds")
        }
    }
}
