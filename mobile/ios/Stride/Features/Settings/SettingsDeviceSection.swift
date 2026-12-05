import SwiftUI

/// This device, Sign out of this device, and the link to the others on the
/// web. Sign out shows even offline or without the plan, since it needs
/// neither. Its question hangs on the button, so the system's action sheet
/// comes from it.
struct SettingsDeviceSection: View {
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    let account: SettingsAccount?
    let signOutLabel: LocalizedStringResource
    let canSignOut: Bool
    let devicesURL: URL?
    let askToSignOut: () -> Void
    /// The question shows, as the system's action sheet.
    @Binding var isConfirmingSignOut: Bool
    /// The question shows as an alert, as it does at the accessibility text
    /// sizes, where an iPad's action sheet, a narrow popover, cut its answer
    /// (W2819).
    @Binding var isConfirmingSignOutInAlert: Bool
    let signOut: () -> Void

    var body: some View {
        SettingsGroup(.settingsThisDevice, identifier: "settings-this-device") {
            if let account {
                SettingsRowText(
                    title: account.deviceName,
                    detail: account.signedInLine(in: locale, zone: timeZone)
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
                .confirmationDialog(
                    Text(.settingsSignOutTitle),
                    isPresented: $isConfirmingSignOut,
                    titleVisibility: .visible
                ) {
                    signOutAnswers
                } message: {
                    Text(.settingsSignOutMessage)
                }
                .alert(Text(.settingsSignOutTitle), isPresented: $isConfirmingSignOutInAlert) {
                    signOutAnswers
                } message: {
                    Text(.settingsSignOutMessage)
                }
            if let devicesURL {
                SettingsDivider()
                SettingsLinkRow(title: .settingsManageDevices, url: devicesURL, identifier: "settings-manage-devices")
            }
        }
    }

    /// Sign out, and Cancel, which only closes the question.
    @ViewBuilder private var signOutAnswers: some View {
        Button(role: .destructive, action: signOut) { Text(.settingsSignOutConfirm) }
        Button(role: .cancel) {} label: { Text(.settingsCancel) }
    }
}
