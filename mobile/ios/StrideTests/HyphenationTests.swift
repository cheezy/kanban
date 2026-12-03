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
