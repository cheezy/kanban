import SwiftUI

/// A row's name in `ink` with its line in `ink-3` under it, and both in
/// `ink-3` while the row is off, as offline, never faded. The name breaks a
/// word too wide for the row with a hyphen (`HyphenatingText`): German
/// "Benutzerdefiniert" broke mid-word with none on the iPhone Duo's outer
/// display at the largest text, already alone on its line (W2972). The
/// line breaks the same way: a German zone, "Nordamerikanische
/// Ostküstenzeit", broke mid-word under the quiet hours switch (D487).
struct SettingsRowText: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HyphenatingText(text: title, style: .body)
                .foregroundStyle((isEnabled ? ColorToken.ink : .ink3).color)
            if let detail {
                HyphenatingText(text: detail, style: .footnote)
                    .foregroundStyle(ColorToken.ink3.color)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
