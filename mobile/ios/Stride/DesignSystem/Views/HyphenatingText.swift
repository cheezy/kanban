import SwiftUI

/// Text in a Stride text style that breaks a word too wide for its line
/// with a hyphen, as the system font does, rather than mid-word with none
/// (`Hyphenation`, W2972). By default it takes the whole width it is
/// offered, which it measures each word against. With `fillsWidth` off it
/// keeps to its text's width, so a count can sit right after it
/// (`HyphenationMarks`). VoiceOver reads the text without the soft hyphens.
/// The words are measured only when the width, the text, the locale or the
/// text size changes, never on every pass of `body`, with one font for all
/// of them: a list such as the time zone picker draws hundreds of rows. A
/// `weight` draws and measures the text heavier than its style, and an
/// `alignment` sets its lines, as an empty state centres its message.
struct HyphenatingText: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var marks = HyphenationMarks()
    let text: String
    let style: StrideTextStyle
    var fillsWidth = true
    var weight: Font.Weight?
    var alignment: TextAlignment = .leading

    var body: some View {
        Text(verbatim: marks.shown(for: text))
            .textStyle(style)
            .fontWeight(weight)
            .multilineTextAlignment(alignment)
            .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: frameAlignment)
            .onGeometryChange(for: Double.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                marks.resize(to: newWidth, isOwnWidth: !fillsWidth, marking: text, locale: locale, measure: measure)
            }
            .onChange(of: text) { remark() }
            .onChange(of: locale) { remark() }
            .onChange(of: textSize) { remark() }
            .accessibilityLabel(Text(verbatim: text))
    }

    private var frameAlignment: Alignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private var measure: (String) -> Double {
        style.measurer(at: UIContentSizeCategory(textSize), weight: weight)
    }

    private func remark() {
        marks.remark(text, locale: locale, measure: measure)
    }
}
