import Foundation
import Testing
@testable import Stride

/// Where a word too wide for its line may break (`Hyphenation`, W2972).
struct HyphenationTests {
    private static let german = Locale(identifier: "de")
    private static let soft = String(Hyphenation.softHyphen)

    /// Ten points a character, so a word's width is plain to see.
    private static func measure(_ word: String) -> Double {
        Double(word.count * 10)
    }

    @Test("a word wider than the line gets soft hyphens at its German syllables")
    func marksAWordTooWide() {
        let marked = Hyphenation.marked("Benutzerdefiniert", locale: Self.german, width: 120, measure: Self.measure)

        #expect(marked == ["Be", "nut", "zer", "de", "fi", "niert"].joined(separator: Self.soft))
        #expect(marked.replacing(Self.soft, with: "") == "Benutzerdefiniert")
    }

    @Test("a word that fits the line is left whole")
    func leavesAWordThatFits() {
        let text = "Ihre Schalter folgen keiner Voreinstellung"

        #expect(Hyphenation.marked(text, locale: Self.german, width: 140, measure: Self.measure) == text)
    }

    @Test("only the word too wide is marked, and the spaces stay")
    func marksOnlyTheWideWord() {
        let marked = Hyphenation.marked("Ihre Benutzerdefiniert Wahl", locale: Self.german, width: 120, measure: Self.measure)

        #expect(marked.hasPrefix("Ihre Be\(Self.soft)nut"))
        #expect(marked.hasSuffix(" Wahl"))
        #expect(marked.replacing(Self.soft, with: "") == "Ihre Benutzerdefiniert Wahl")
    }

    @Test(
        "a hyphen or a slash ends a word, so only the part after it is measured",
        arguments: ["-", "\u{2010}", "/"]
    )
    func measuresAfterABreak(mark: String) {
        // "Push-Mitteilungen" is wider than the line, but the line can break
        // after its hyphen, and "Mitteilungen" fits.
        let text = "die Push\(mark)Mitteilungen"

        #expect(Hyphenation.marked(text, locale: Self.german, width: 120, measure: Self.measure) == text)
    }

    @Test("a name from code takes no hyphen, and the word beside it still does", arguments: ["after_doing", "before_review"])
    func leavesACodeNameWhole(name: String) {
        let marked = Hyphenation.marked("\(name) fehlgeschlagen", locale: Self.german, width: 50, measure: Self.measure)

        #expect(marked.hasPrefix("\(name) fehl"), "\(marked)")
        #expect(marked.dropFirst(name.count).contains(Hyphenation.softHyphen), "\(marked)")
    }

    @Test("a whole word stays whole in a width it overruns by less than it is drawn narrower")
    func wholeStaysWhole() {
        // Measured 110 wide, drawn a little narrower.
        let text = "Wartet auf Überprüfung"

        #expect(marks(text, width: 106, current: text) == text)
        #expect(marks(text, width: 105, current: text).contains(Hyphenation.softHyphen))
        #expect(marks(text, width: 106, current: nil).contains(Hyphenation.softHyphen), "a new text is judged by its width alone")
    }

    @Test("a marked word loses its marks only once the width has room to spare")
    func marksStayUntilThereIsRoom() {
        let text = "Wartet auf Überprüfung"
        let marked = marks(text, width: 80, current: nil)

        #expect(marks(text, width: 114, current: marked) == marked)
        #expect(marks(text, width: 115, current: marked) == text)
        #expect(marks(text, width: 110, current: nil) == text, "a new text is judged by its width alone")
    }

    @Test("each word keeps its own marks")
    func eachWordKeepsItsOwnMarks() {
        // Both words are 90 wide; only the last was marked.
        let current = ["Benutzung Be", "nut", "zung"].joined(separator: Self.soft)

        #expect(marks("Benutzung Benutzung", width: 90, current: current) == current)
    }

    @Test("a narrow text is given two points, more than its hundredths would", arguments: [(31.5, false), (32.5, true)])
    func narrowTextHasTwoPoints(measured: Double, takesMarks: Bool) {
        let text = "Untätig"
        let marked = Hyphenation.marked(text, locale: Self.german, width: 30, current: text) { _ in measured }

        #expect(marked.contains(Hyphenation.softHyphen) == takesMarks)
    }

    @Test("a text keeps its marks for its own width's sake, and is judged afresh by a line's", arguments: [true, false])
    func ownWidthOrLine(isOwnWidth: Bool) {
        let text = "Wartet auf Überprüfung"
        var marks = HyphenationMarks()
        marks.resize(to: 80, isOwnWidth: isOwnWidth, marking: text, locale: Self.german, measure: Self.measure)
        #expect(marks.shown(for: text).contains(Hyphenation.softHyphen))

        marks.resize(to: 112, isOwnWidth: isOwnWidth, marking: text, locale: Self.german, measure: Self.measure)

        #expect(marks.shown(for: text).contains(Hyphenation.softHyphen) == isOwnWidth)
    }

    @Test("a new text shows unmarked until its marks are made, at the width the last one had")
    func newText() {
        var marks = HyphenationMarks()
        marks.resize(to: 60, isOwnWidth: true, marking: "Untätig", locale: Self.german, measure: Self.measure)
        #expect(marks.shown(for: "Überprüfung") == "Überprüfung")

        marks.remark("Überprüfung", locale: Self.german, measure: Self.measure)

        #expect(marks.shown(for: "Überprüfung").contains(Hyphenation.softHyphen))
        #expect(marks.shown(for: "Untätig") == "Untätig")
    }

    @Test("a new text size judges the words by the width alone")
    func newTextSize() {
        let text = "Wartet auf Überprüfung"
        var marks = HyphenationMarks()
        marks.resize(to: 80, isOwnWidth: true, marking: text, locale: Self.german, measure: Self.measure)

        marks.remark(text, locale: Self.german) { Self.measure($0) * 0.72 }

        #expect(marks.shown(for: text) == text)
    }

    @Test(
        "the marks of a text that keeps to its own width settle in every room",
        arguments: ["Wartet auf Überprüfung", "Implementiert · 23 Min.", "after_doing fehlgeschlagen", "Untätig"],
        [0.97, 1, 1.03]
    )
    func marksSettle(text: String, drawnAt scale: Double) {
        // From four characters to one line of it all, a tenth of a point at
        // a time. The text is drawn a little narrower or wider than it
        // measures.
        let unsettled = (400...2700).map { Double($0) / 10 }.filter { room in
            var marks = HyphenationMarks()
            var last: [HyphenationMarks] = []
            for _ in 0..<8 {
                let width = Self.ownWidth(of: marks.shown(for: text), in: room, drawnAt: scale)
                marks.resize(to: width, isOwnWidth: true, marking: text, locale: Self.german, measure: Self.measure)
                last.append(marks)
            }
            return Set(last.suffix(2)).count > 1
        }

        #expect(unsettled.isEmpty, "never settles in \(unsettled.count) rooms, the first \(unsettled.first ?? 0)")
    }

    /// The marks of a German text that shows as `current`.
    private func marks(_ text: String, width: Double, current: String?) -> String {
        Hyphenation.marked(text, locale: Self.german, width: width, current: current, measure: Self.measure)
    }

    /// The widest line of `text` in `room`, rounded down to a pixel, as
    /// SwiftUI lays it out: a line takes each piece that fits, a break at a
    /// soft hyphen draws one, and a piece wider than the room breaks anywhere.
    private static func ownWidth(of text: String, in room: Double, drawnAt scale: Double) -> Double {
        func width(_ line: String) -> Double {
            let drawn = line.filter { $0 != Hyphenation.softHyphen }.trimmingCharacters(in: .whitespaces)
            return (measure(drawn) + (line.last == Hyphenation.softHyphen ? 10 : 0)) * scale
        }

        var pieces: [String] = [""]
        for character in text {
            pieces[pieces.count - 1].append(character)
            if character == " " || character == Hyphenation.softHyphen { pieces.append("") }
        }

        var widest = 0.0
        var line = ""
        for piece in pieces {
            if !line.isEmpty, width(line + piece) > room {
                widest = max(widest, width(line))
                line = ""
            }
            line += piece
            while width(line) > room, line.count > 1 {
                let fits = max(1, Int(room / (10 * scale)))
                widest = max(widest, width(String(line.prefix(fits))))
                line = String(line.dropFirst(fits))
            }
        }

        return (max(widest, width(line)) * 3).rounded(.down) / 3
    }

    @Test("nothing is marked before the line's width is known")
    func waitsForTheWidth() {
        #expect(Hyphenation.marked("Benutzerdefiniert", locale: Self.german, width: 0, measure: Self.measure) == "Benutzerdefiniert")
    }

    @Test("a locale with no hyphenation rules is left alone")
    func leavesJapaneseAlone() {
        let text = "カスタム設定の説明文です"

        #expect(Hyphenation.marked(text, locale: Locale(identifier: "ja"), width: 20, measure: Self.measure) == text)
    }

    @Test("an upper-case style measures a word as the capitals it draws")
    func upperCaseStyleMeasuresCapitals() {
        // A card section's heading is drawn in capitals, and "ß" becomes
        // "SS", one letter wider in the monospaced label style (W2972).
        let given = StrideTextStyle.label.width(of: "Straße", at: .large)
        let drawn = StrideTextStyle.label.width(of: "STRASSE", at: .large)
        let oneLetterShorter = StrideTextStyle.label.width(of: "STRASE", at: .large)

        #expect(abs(given - drawn) < 0.01, "measured \(given), drawn \(drawn)")
        // Seven letters, measured wider than six, so not a constant.
        #expect(given > oneLetterShorter + 1, "measured \(given), six letters \(oneLetterShorter)")
    }

    @Test("a weight measures text as heavy as it is drawn")
    func weightMeasuresHeavierText() {
        // A notification sample's title is drawn semibold in the regular
        // subheadline, so it is measured semibold (D489, W2974).
        let word = "Benachrichtigungen"
        let style = StrideTextStyle.subheadline
        let regular = style.measurer(at: .large)(word)
        let semibold = style.measurer(at: .large, weight: .semibold)(word)

        #expect(semibold > regular + 1, "semibold \(semibold), regular \(regular)")
    }

    @Test("with no weight given, a style measures at its own weight")
    func noWeightMeasuresTheStylesOwn() throws {
        // Callout is medium, so a default of regular would measure it lighter.
        let style = StrideTextStyle.callout
        try #require(style.weight == .medium)
        let word = "Benachrichtigungen"
        let unset = style.measurer(at: .large)(word)
        let own = style.measurer(at: .large, weight: .medium)(word)
        let regular = style.measurer(at: .large, weight: .regular)(word)

        #expect(abs(unset - own) < 0.01, "unset \(unset), medium \(own)")
        #expect(unset > regular + 0.5, "unset \(unset), regular \(regular)")
    }
}
