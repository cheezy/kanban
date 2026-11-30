import SwiftUI

/// A row that opens a page outside the sheet: iOS Settings or the web.
struct SettingsLinkRow: View {
    let title: LocalizedStringResource
    let url: URL
    let identifier: String

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 8) {
                Text(title)
                    .textStyle(.body)
                    .foregroundStyle(ColorToken.strideOrangeInk.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
        .accessibilityIdentifier(identifier)
    }
}
