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
    /// finds no point to break at. A word with an underscore is a name from
    /// code, such as `after_doing`, and takes none either: the hyphen would
    /// read as part of it.
    ///
    /// Where `width` is the text's own rather than its line's, the marks
    /// change the width they are made from, and a word is drawn a few points
    /// narrower or wider than it measures. Pass the text as it is `current`ly
    /// marked then: a word changes only when the width says so by more than
    /// `slack`. Without it German "Wartet auf Überprüfung" took its marks and
    /// lost them again without end, and the app froze (W3459).
    static func marked(
        _ text: String,
        locale: Locale,
        width: Double,
        current: String? = nil,
        measure: (String) -> Double
    ) -> String {
        guard width > 0 else { return text }

        let currentWords = current?.split(omittingEmptySubsequences: false, whereSeparator: isBreak) ?? []
        var place = 0
        var result = ""
        var word = ""

        func endWord() {
            var room = width
            if place < currentWords.count {
                room += currentWords[place].contains(softHyphen) ? -slack(at: width) : slack(at: width)
            }
            result += markedWord(word, locale: locale, width: room, measure: measure)
            word = ""
            place += 1
        }

        for character in text {
            if isBreak(character) {
                endWord()
                result.append(character)
            } else {
                word.append(character)
            }
        }
        endWord()

        return result
    }

    /// More than a drawn word differs from its measure, which was up to 3% of
    /// it, and a pixel of rounding.
    private static func slack(at width: Double) -> Double {
        max(2, width * 0.04)
    }

    /// Spaces and hyphens, where a line can already break, end a word.
    private static func isBreak(_ character: Character) -> Bool {
        character.isWhitespace || character == "-" || character == "\u{2010}" || character == "/"
    }

    private static func markedWord(_ word: String, locale: Locale, width: Double, measure: (String) -> Double) -> String {
        guard !word.isEmpty, !word.contains("_"), measure(word) > width else { return word }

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
