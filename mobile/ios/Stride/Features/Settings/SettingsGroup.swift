import SwiftUI

/// One of the sheet's groups (`.group`): its heading in small capitals
/// above, and its rows on `surface`, which put a `SettingsDivider` between
/// each other.
struct SettingsGroup<Content: View>: View {
    let heading: LocalizedStringResource?
    let identifier: String
    let content: Content

    init(_ heading: LocalizedStringResource? = nil, identifier: String, @ViewBuilder content: () -> Content) {
        self.heading = heading
        self.identifier = identifier
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let heading {
                Text(heading)
                    .textStyle(.footnote)
                    .textCase(.uppercase)
                    .foregroundStyle(ColorToken.ink2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 16)
            }
            // The design's `.group` radius, 12, which no token holds.
            VStack(spacing: 0) { content }
                .background(ColorToken.surface.color, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(ColorToken.line.color, lineWidth: 1) }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(identifier)
        }
    }
}
