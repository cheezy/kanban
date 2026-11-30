import SwiftUI

/// This device, Sign out of this device, and the link to the others on the
/// web. Sign out shows even offline or without the plan, since it needs
/// neither.
struct SettingsDeviceSection: View {
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    let account: SettingsAccount?
    let signOutLabel: LocalizedStringResource
    let canSignOut: Bool
    let devicesURL: URL?
    let askToSignOut: () -> Void

    var body: some View {
        SettingsGroup(.settingsThisDevice, identifier: "settings-this-device") {
            if let account {
                SettingsRowText(
                    title: Text(verbatim: account.deviceName),
                    detail: Text(verbatim: account.signedInLine(in: locale, zone: timeZone))
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: 48)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings-device")
                SettingsDivider()
            }
            Button(action: askToSignOut) { Text(signOutLabel) }
                .buttonStyle(SignOutButtonStyle())
                .disabled(!canSignOut)
                .accessibilityIdentifier("settings-sign-out")
            if let devicesURL {
                SettingsDivider()
                SettingsLinkRow(title: .settingsManageDevices, url: devicesURL, identifier: "settings-manage-devices")
            }
        }
    }
}
