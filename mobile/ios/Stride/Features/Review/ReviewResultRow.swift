import SwiftUI

/// A label on the left and its result on the right, stacked under it at
/// the accessibility text sizes. The label breaks a word too wide for its
/// line with a hyphen (`HyphenatingText`): German "Sicherheitsprüfung" broke
/// mid-word with none on the iPhone Duo's outer display at the largest text
/// (D489, W2974).
struct ReviewResultRow<Result: View>: View {
    let label: LocalizedStringResource
    @ViewBuilder let result: Result

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale

    /// Side by side, with the label wrapping first, and stacked at the
    /// accessibility sizes. The choice follows the text size rather than
    /// what fits, so the row does not swap layouts while the text grows.
    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            name(fillsWidth: stacked == false)
            result
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func name(fillsWidth: Bool) -> some View {
        HyphenatingText(text: label.resolved(in: locale), style: .callout, fillsWidth: fillsWidth)
            .foregroundStyle(ColorToken.ink.color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
