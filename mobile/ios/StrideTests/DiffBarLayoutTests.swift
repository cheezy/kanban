import Foundation
import Testing
import UIKit

@testable import Stride

/// How the file screen's bar lays out its three buttons for its width and
/// for where it sits (W2819).
@Suite(.timeLimit(.minutes(1)))
struct DiffBarLayoutTests {
    @Test("a pinned bar keeps its buttons side by side from a phone's width up", arguments: [375.0, 402, 466, 640, 1024])
    func sideBySideFromAPhonesWidth(width: Double) {
        #expect(DiffBarLayout(width: width, inline: false) == .sideBySide)
    }

    @Test("a pinned bar narrower than a phone stacks its buttons", arguments: [0.0, 320, 374.9])
    func stacksBelowAPhonesWidth(width: Double) {
        #expect(DiffBarLayout(width: width, inline: false) == .stacked)
    }

    @Test("a pinned bar not yet measured starts side by side")
    func startsSideBySide() {
        #expect(DiffBarLayout(width: nil, inline: false) == .sideBySide)
    }

    @Test("the bar at the end of the diff stacks at any width", arguments: [nil, 320.0, 375, 1024])
    func inlineAlwaysStacks(width: Double?) {
        #expect(DiffBarLayout(width: width, inline: true) == .stacked)
    }

    /// The file bar's two buttons that show words side by side.
    enum WordedButton: CaseIterable, Sendable {
        case backToVerdicts
        case nextFile

        var label: LocalizedStringResource {
            switch self {
            case .backToVerdicts: .diffBackToVerdicts
            case .nextFile: .diffNextFile
            }
        }

        /// The room for the button's words in a bar `barWidth` wide: the
        /// bar less its two 16-point margins (`PinnedBar`), its two 8-point
        /// gaps and Previous file's 44-point tap target (`DiffBottomBar`),
        /// halved, less a button's 14 points of padding at either side
        /// (`StrideButtonStyle`). Next file's words share theirs with its
        /// chevron, taken as 16 points, and a 6-point gap.
        func room(inBarOf barWidth: Double) -> Double {
            let words = (barWidth - 2 * 16 - 2 * 8 - 44) / 2 - 2 * 14
            switch self {
            case .backToVerdicts: return words
            case .nextFile: return words - 16 - 6
            }
        }
    }

    /// At the narrowest bar that stays side by side and the largest text
    /// below the accessibility sizes, every word of the two worded buttons
    /// fits its button, so none breaks in its middle. Japanese and Chinese
    /// write no spaces and break between any two characters, so they have
    /// no word to break (W2819 skill review).
    @Test(
        "every word of the file bar fits at the narrowest width that keeps it side by side",
        arguments: ["de", "en", "es", "fr", "pt"], WordedButton.allCases
    )
    func wordsFitAtTheNarrowestSideBySide(language: String, button: WordedButton) throws {
        let measure = StrideTextStyle.body.measurer(at: .extraExtraExtraLarge, weight: .medium)
        let room = button.room(inBarOf: DiffBarLayout.sideBySideWidth)
        let words = button.label.resolved(in: Locale(identifier: language)).split(separator: " ").map(String.init)
        try #require(words.isEmpty == false)

        for word in words {
            let width = measure(word)
            #expect(width <= room, "\(word) measures \(width) points in \(room)")
        }
    }
}
