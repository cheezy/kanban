import Foundation
import SwiftUI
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

    /// The file bar's three buttons stacked, each with its words, built
    /// from the views `DiffBottomBar` draws (`DiffBackButton`,
    /// `DiffPreviousButton`, `DiffNextButton`), so the measurement is of
    /// what the bar draws.
    enum StackedButton: CaseIterable, Sendable {
        case backToVerdicts
        case previousFile
        case nextFile

        var label: LocalizedStringResource {
            switch self {
            case .backToVerdicts: .diffBackToVerdicts
            case .previousFile: .diffPreviousFile
            case .nextFile: .diffNextFile
            }
        }

        /// The bar's button with `word` as its only text, Previous file in
        /// words as the stacked bar shows it.
        @MainActor
        @ViewBuilder
        func button(showing word: String) -> some View {
            switch self {
            case .backToVerdicts:
                DiffBackButton(title: Text(verbatim: word)) {}
            case .previousFile:
                DiffPreviousButton(title: Text(verbatim: word), worded: true) {}
            case .nextFile:
                DiffNextButton(title: Text(verbatim: word)) {}
            }
        }
    }

    /// The width a view asks for at `size` when offered all it wants: the
    /// stride button style's text, padding and chevron as SwiftUI lays them
    /// out, so the chevron and its gap are measured at that size, not
    /// guessed.
    @MainActor
    private static func idealWidth(of view: some View, at size: DynamicTypeSize = .accessibility5) -> Double {
        let host = UIHostingController(
            rootView: view
                .fixedSize()
                .environment(\.dynamicTypeSize, size)
        )

        return Double(host.sizeThatFits(in: CGSize(width: 10_000, height: 10_000)).width)
    }

    /// The text size reaches the hosted button: the same word asks for far
    /// more room at the largest text than at the default, so the fits below
    /// are measured at the largest text and not at the default.
    @MainActor
    @Test("the measured button grows with the text size")
    func measurementFollowsTheTextSize() {
        let button = StackedButton.nextFile.button(showing: "Weiter")
        let largest = Self.idealWidth(of: button, at: .accessibility5)
        let standard = Self.idealWidth(of: button, at: .large)
        #expect(largest > standard * 1.5, "Weiter needs \(largest) points at the largest text and \(standard) at the default")
    }

    /// At the largest text, where the bar always stacks at the end of the
    /// diff, every word of the three buttons fits its button with its
    /// chevron in the narrowest window the app can have, an iPad's 320
    /// points less the diff's 16-point margins, so none breaks in its
    /// middle. Japanese and Chinese write no spaces and break between any
    /// two characters, so they have no word to break (W3029).
    @MainActor
    @Test(
        "every word of the stacked file bar fits at the largest text in the narrowest window",
        arguments: ["de", "en", "es", "fr", "pt"], StackedButton.allCases
    )
    func wordsFitStackedAtTheLargestText(language: String, button: StackedButton) throws {
        let room = 320.0 - 2 * 16
        let words = button.label.resolved(in: Locale(identifier: language)).split(separator: " ").map(String.init)
        try #require(words.isEmpty == false)

        for word in words {
            let width = Self.idealWidth(of: button.button(showing: word))
            #expect(width <= room, "\(word) needs \(width) points with its padding and chevron in \(room)")
        }
    }

    /// The measurement can fail: a word longer than any the bar holds needs
    /// more than the room, so a fit above is not a measurement that always
    /// passes.
    @MainActor
    @Test("a word too long for the stacked bar measures wider than its room")
    func aTooLongWordDoesNotFit() {
        let width = Self.idealWidth(of: StackedButton.nextFile.button(showing: "Donaudampfschifffahrtsgesellschaft"))
        #expect(width > 320.0 - 2 * 16, "the long word needs only \(width) points")
    }
}
