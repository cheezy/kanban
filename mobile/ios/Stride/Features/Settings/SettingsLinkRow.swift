import SwiftUI

/// A row that opens a page outside the sheet: iOS Settings or the web. Its
/// title breaks a word too wide for the row with a hyphen
/// (`HyphenatingText`): beside the arrow, German "Einstellungen" broke
/// mid-word on the iPhone Duo's outer display at the largest text (W2972).
struct SettingsLinkRow: View {
    @Environment(\.locale) private var locale
    let title: LocalizedStringResource
    let url: URL
    let identifier: String

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 8) {
                HyphenatingText(text: title.resolved(in: locale), style: .body)
                    .foregroundStyle(ColorToken.strideOrangeInk.color)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "arrow.up.forward")
                    .foregroundStyle(ColorToken.strideOrangeInk.color)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowButtonStyle())
        // VoiceOver says "link", which leaves the app, not "button".
        .accessibilityAddTraits(.isLink)
        .accessibilityRemoveTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }
}
