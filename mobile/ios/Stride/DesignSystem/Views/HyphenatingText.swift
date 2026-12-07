import SwiftUI

/// Text in a Stride text style that breaks a word too wide for its line
/// with a hyphen, as the system font does, rather than mid-word with none
/// (`Hyphenation`, W2972). By default it takes the whole width it is
/// offered, which it measures each word against. With `fillsWidth` off it
/// keeps to its text's width, so a count can sit right after it: a word too
/// wide still fills the line it overruns, so the width it reports is that
/// line's, and once marked the word stays too wide for it, so the marks
/// settle. VoiceOver reads the text without the soft hyphens. The words are
/// measured only when the width, the text, the locale or the text size
/// changes, never on every pass of `body`, with one font for all of them: a
/// list such as the time zone picker draws hundreds of rows. A `weight`
/// draws and measures the text heavier than its style, and an `alignment`
/// sets its lines, as an empty state centres its message.
struct HyphenatingText: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var width: Double = 0
    @State private var marked = ""
    @State private var markedFrom = ""
    let text: String
    let style: StrideTextStyle
    var fillsWidth = true
    var weight: Font.Weight?
    var alignment: TextAlignment = .leading

    var body: some View {
        // Until the marks for this text are made, the text shows unmarked.
        Text(verbatim: markedFrom == text ? marked : text)
            .textStyle(style)
            .fontWeight(weight)
            .multilineTextAlignment(alignment)
            .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: frameAlignment)
            .onGeometryChange(for: Double.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                width = newWidth
                mark()
            }
            .onChange(of: text) { mark() }
            .onChange(of: locale) { mark() }
            .onChange(of: textSize) { mark() }
            .accessibilityLabel(Text(verbatim: text))
    }

    private var frameAlignment: Alignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private func mark() {
        let measure = style.measurer(at: UIContentSizeCategory(textSize), weight: weight)
        marked = Hyphenation.marked(text, locale: locale, width: width, measure: measure)
        markedFrom = text
    }
}
