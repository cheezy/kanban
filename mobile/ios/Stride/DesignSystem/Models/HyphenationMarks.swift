import Foundation

/// The soft hyphens a `HyphenatingText` shows in its text at its width
/// (`Hyphenation`). A text that keeps to its own width gets a new width from
/// each change of its marks, so there the marks it has count; anything else
/// is judged by the width alone.
struct HyphenationMarks: Hashable, Sendable {
    private var width: Double = 0
    private var text = ""
    private var marked = ""

    /// What to draw for `text`: unmarked until the marks for it are made.
    func shown(for text: String) -> String {
        self.text == text ? marked : text
    }

    /// The marks at a new width, which `isOwnWidth` says is the text's and
    /// not its line's.
    mutating func resize(
        to newWidth: Double,
        isOwnWidth: Bool,
        marking text: String,
        locale: Locale,
        measure: (String) -> Double
    ) {
        width = newWidth
        mark(text, locale: locale, current: isOwnWidth && self.text == text ? marked : nil, measure: measure)
    }

    /// The marks made afresh for a new text, locale or text size.
    mutating func remark(_ text: String, locale: Locale, measure: (String) -> Double) {
        mark(text, locale: locale, current: nil, measure: measure)
    }

    private mutating func mark(_ text: String, locale: Locale, current: String?, measure: (String) -> Double) {
        marked = Hyphenation.marked(text, locale: locale, width: width, current: current, measure: measure)
        self.text = text
    }
}
