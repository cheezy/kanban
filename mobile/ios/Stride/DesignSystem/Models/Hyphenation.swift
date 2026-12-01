import Foundation

/// Where a word too wide for its line may break. SwiftUI hyphenates text
/// in the system font but never in Geist, so a word wider than its line
/// broke wherever the line ran out, with no hyphen: German
/// "Benutzerdefiniert" as "Benutzerdefinie" and "rt" on the iPhone Duo's
/// outer display at the largest text (W2972). A soft hyphen (U+00AD) is a
/// break SwiftUI takes in any font, drawing a hyphen only where it breaks
/// the line there.
enum Hyphenation {
    static let softHyphen: Character = "\u{AD}"

    /// `text` with a soft hyphen at each point `locale`'s rules allow inside
    /// each word wider than `width`, as `measure` gives a word's width. A
    /// word that fits is left whole, so it still moves to the next line
    /// whole rather than breaking at a mark. The text comes back unchanged
    /// while the width is not known (0), and in a locale with no
    /// hyphenation rules, such as Japanese or Chinese, where Core Foundation
    /// finds no point to break at.
    static func marked(_ text: String, locale: Locale, width: Double, measure: (String) -> Double) -> String {
        guard width > 0 else { return text }

        var result = ""
        var word = ""
        for character in text {
            if isBreak(character) {
                result += markedWord(word, locale: locale, width: width, measure: measure)
                result.append(character)
                word = ""
            } else {
                word.append(character)
            }
        }

        return result + markedWord(word, locale: locale, width: width, measure: measure)
    }

    /// Spaces and hyphens, where a line can already break, end a word.
    private static func isBreak(_ character: Character) -> Bool {
        character.isWhitespace || character == "-" || character == "\u{2010}" || character == "/"
    }

    private static func markedWord(_ word: String, locale: Locale, width: Double, measure: (String) -> Double) -> String {
        guard !word.isEmpty, measure(word) > width else { return word }

        let marked = NSMutableString(string: word)
        for point in points(in: word, locale: locale) {
            marked.insert(String(softHyphen), at: point)
        }

        return marked as String
    }

    /// The UTF-16 offsets inside `word` where a hyphen may go, from the end
    /// back, so inserting at each in turn leaves the earlier ones in place.
    private static func points(in word: String, locale: Locale) -> [Int] {
        let string = word as CFString
        let length = CFStringGetLength(string)
        var points: [Int] = []
        var before = length
        while before > 0 {
            let point = CFStringGetHyphenationLocationBeforeIndex(
                string, before, CFRange(location: 0, length: length), 0, locale as CFLocale, nil
            )
            guard point != kCFNotFound, point > 0, point < before else { break }
            points.append(point)
            before = point
        }

        return points
    }
}
