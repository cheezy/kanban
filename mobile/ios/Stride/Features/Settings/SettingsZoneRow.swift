import SwiftUI

/// The zone quiet hours follow, which opens the Time zone list.
struct SettingsZoneRow: View {
    @Environment(\.locale) private var locale
    let zoneName: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                SettingsRowText(title: LocalizedStringResource.settingsTimeZone.resolved(in: locale), detail: Text(verbatim: zoneName))
                Image(systemName: "chevron.right")
                    .foregroundStyle(ColorToken.ink3.color)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings-zone")
    }
}
