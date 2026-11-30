import SwiftUI

/// The person at the top of the sheet: their avatar, name and Organization.
struct SettingsAccountRow: View {
    let account: SettingsAccount

    var body: some View {
        HStack(spacing: 12) {
            AgentAvatar(account.avatar)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: account.name)
                    .textStyle(.headline)
                    .foregroundStyle(ColorToken.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                if let organization = account.organization {
                    Text(verbatim: organization)
                        .textStyle(.footnote)
                        .foregroundStyle(ColorToken.ink2.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings-account")
    }
}
