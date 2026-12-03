import SwiftUI

/// A preset, or the Custom line, with a check when it is the one the
/// switches follow. At the accessibility sizes the check goes above the
/// text, which beside it broke German "Benutzerdefiniert" mid-word on an
/// iPhone 18 Pro (W2814).
struct SettingsModeRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var isEnabled
    /// The check's side, which grows with the text so the larger glyph
    /// stays inside it rather than reaching into the title.
    @ScaledMetric(relativeTo: .body) private var checkSide: CGFloat = 22
    let title: String
    let detail: String
    let isSelected: Bool
    /// Nil for the Custom line, which is not a choice.
    let choose: (() -> Void)?

    var body: some View {
        if let choose {
            Button(action: choose) { label }
                .buttonStyle(SettingsRowButtonStyle())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("settings-mode")
        } else {
            label
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isSelected)
                .accessibilityIdentifier("settings-custom")
        }
    }

    private var label: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            if isSelected || !typeSize.isAccessibilitySize {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle((isEnabled ? ColorToken.strideOrangeInk : .ink3).color)
                    .frame(width: checkSide, height: checkSide)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            SettingsRowText(title: title, detail: detail)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}
