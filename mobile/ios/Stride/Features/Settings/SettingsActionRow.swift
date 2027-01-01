import SwiftUI

/// A row that does something in the app, such as Turn on notifications, in
/// the link rows' orange but semibold and with no arrow, since nothing opens
/// outside. Its title breaks a word too wide for the row with a hyphen, as a
/// link row's does, and turns to `ink-3` while the row is off, never faded.
struct SettingsActionRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.isEnabled) private var isEnabled
    let title: LocalizedStringResource
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HyphenatingText(text: title.resolved(in: locale), style: .body, weight: .semibold)
                .foregroundStyle((isEnabled ? ColorToken.strideOrangeInk : .ink3).color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: 48)
                .contentShape(.rect)
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityIdentifier(identifier)
    }
}
