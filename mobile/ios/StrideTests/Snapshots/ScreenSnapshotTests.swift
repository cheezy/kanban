import SwiftUI
import Testing

@testable import Stride

/// Every screen in every state, drawn whole against the fixtures. There is
/// no stored image to compare with: each drawing is held to what must be
/// true of it in its appearance, text size and width, so a new simulator or
/// iOS version changes nothing here. CI runs the suite on both devices.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct ScreenSnapshotTests {
    private static let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
    private static let english = Locale(identifier: "en")
    private static let german = Locale(identifier: "de")

    @Test("each screen in light and dark at default and largest text", arguments: ScreenCase.everywhere)
    func themesAndTextSizes(_ screen: ScreenCase) async throws {
        let subject = try await screen.build()
        try #require(subject.holds(), "the screen is not in its state before the drawings")

        let light = try draw(subject, of: screen, in: .light)
        let dark = try draw(subject, of: screen, in: .dark)
        let lightLargest = try draw(subject, of: screen, in: .light, textSize: Self.largest)
        let darkLargest = try draw(subject, of: screen, in: .dark, textSize: Self.largest)

        #expect(subject.holds(), "a drawing moved the screen out of its state")
        expectTheme(.light, in: light, of: screen)
        expectTheme(.dark, in: dark, of: screen)
        expectTheme(.light, in: lightLargest, of: screen)
        expectTheme(.dark, in: darkLargest, of: screen)
        #expect(light.pixels != dark.pixels, "light and dark drew the same")
        #expect(lightLargest.pixels != darkLargest.pixels, "light and dark drew the same at the largest text")
        expectSameExtent(light, dark)
        expectSameExtent(lightLargest, darkLargest)
        guard screen.hasText else { return }

        #expect(lightLargest.pixels != light.pixels, "the largest text drew as the default does")
        // A tall drawing shows a scrolled screen whole, so larger text
        // reaches further down it; a phone's height, or an iPad's window
        // lying down, is full either way.
        if light.height > 844 {
            #expect(lightLargest.drawnRows > light.drawnRows, "rows \(lightLargest.drawnRows) and \(light.drawnRows)")
            #expect(darkLargest.drawnRows > dark.drawnRows, "rows \(darkLargest.drawnRows) and \(dark.drawnRows)")
        }
    }

    @Test("each screen on iPad", arguments: ScreenCase.onPad)
    func onPad(_ screen: ScreenCase) async throws {
        let layout = try #require(screen.pad)
        let subject = try await screen.build()
        try #require(subject.holds(), "the screen is not in its state before the drawings")

        let upright = try draw(subject, of: screen, in: .light, sizeClass: .regular, width: 820, height: 1_180)
        let lyingDown = try draw(subject, of: screen, in: .dark, sizeClass: .regular, width: 1_180, height: 820)
        // The shell is drawn in a compact width at both sizes too, to tell
        // its sidebar's layout from its tab bar's.
        var compact: (upright: Drawing, lyingDown: Drawing)?
        if layout == .sidebar {
            compact = (
                try draw(subject, of: screen, in: .light, sizeClass: .compact, width: 820, height: 1_180),
                try draw(subject, of: screen, in: .dark, sizeClass: .compact, width: 1_180, height: 820)
            )
        }

        #expect(subject.holds(), "a drawing moved the screen out of its state")
        // A sidebar fills the top left corner, so the shell's background is
        // read at the top right.
        let besideSidebar = layout == .sidebar
        expectTheme(.light, in: upright, of: screen, besideSidebar: besideSidebar)
        expectTheme(.dark, in: lyingDown, of: screen, besideSidebar: besideSidebar)
        switch layout {
        case .column(let widest):
            expectColumn(atMost: widest, in: upright)
            expectColumn(atMost: widest, in: lyingDown)
        case .fills:
            // The widest readable column is 640 points and its tolerance 12.
            expectFills(upright, past: 652)
            expectFills(lyingDown, past: 700)
        case .sheet:
            break
        case .sidebar:
            let compact = try #require(compact)
            #expect(upright.pixels != compact.upright.pixels, "upright, the regular width drew as the compact one does")
            #expect(lyingDown.pixels != compact.lyingDown.pixels, "lying down, the regular width drew as the compact one does")
        }
    }

    @Test("each screen's states draw differently", arguments: ScreenCase.screens)
    func statesDiffer(_ name: String) async throws {
        var drawings: [[UInt8]] = []
        for state in ScreenCase.states(of: name) {
            let subject = try await state.build()
            try #require(subject.holds(), "\(state.testDescription) is not in its state before the drawing")
            drawings.append(try draw(subject, of: state, in: .light).pixels)
            #expect(subject.holds(), "the drawing moved \(state.testDescription) out of its state")
        }

        #expect(Set(drawings).count == drawings.count, "two of \(drawings.count) states drew the same")
    }

    @Test("each screen in German at the largest text", arguments: ScreenCase.german)
    func inGerman(_ screen: ScreenCase) async throws {
        let subject = try await screen.build()
        try #require(subject.holds(), "the screen is not in its state before the drawings")

        let english = try draw(subject, of: screen, in: .light, textSize: Self.largest)
        let german = try draw(subject, of: screen, in: .light, textSize: Self.largest, locale: Self.german)

        #expect(subject.holds(), "a drawing moved the screen out of its state")
        expectTheme(.light, in: german, of: screen)
        #expect(german.pixels != english.pixels, "German drew as English does")
    }

    // MARK: Drawing

    /// The screen in one appearance, text size, language and window. Every
    /// drawing names its size class, since a window's width does not set it.
    /// A test that names no window gets the case's own: a phone's, or an
    /// iPad's lying down for a screen only an iPad shows.
    private func draw(
        _ subject: ScreenSubject,
        of screen: ScreenCase,
        in style: UIUserInterfaceStyle,
        textSize: UIContentSizeCategory = .large,
        locale: Locale = Self.english,
        sizeClass: UIUserInterfaceSizeClass? = nil,
        width: Int? = nil,
        height: Int? = nil
    ) throws -> Drawing {
        let onPad = screen.isOnlyOnPad

        return try Drawing(
            of: subject.view.environment(\.locale, locale),
            in: style,
            textSize: textSize,
            sizeClass: sizeClass ?? (onPad ? .regular : .compact),
            width: width ?? (onPad ? 1_180 : 390),
            height: height ?? (onPad ? 820 : screen.height)
        )
    }

    // MARK: Expectations

    /// The screen fills its window with its background in this appearance,
    /// draws something on it, shows its text in the appearance's ink, and
    /// leaves no wide surface of the other appearance.
    private func expectTheme(
        _ style: UIUserInterfaceStyle,
        in drawing: Drawing,
        of screen: ScreenCase,
        besideSidebar: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let theme = style == .dark ? "dark" : "light"
        let system: [UInt8] = style == .dark ? [0, 0, 0] : [255, 255, 255]
        let background = screen.background?.rgb(in: style) ?? system
        let corner = besideSidebar ? drawing.trailingCorner : drawing.corner
        let distance = zip(corner, background).map { abs(Int($0) - Int($1)) }.max() ?? 255
        #expect(distance <= 6, "the \(theme) corner is \(corner), not \(background)", sourceLocation: sourceLocation)

        let first = drawing.firstDrawnRow
        let last = drawing.lastDrawnRow
        guard first >= 0 else {
            Issue.record("nothing is drawn in \(theme)", sourceLocation: sourceLocation)
            return
        }

        if screen.hasText {
            let extreme = style == .dark ? drawing.lightest : drawing.darkest
            let stands = style == .dark ? extreme > 140 : extreme < 120
            #expect(stands, "the \(theme) ink's green is \(extreme)", sourceLocation: sourceLocation)
        }
        let light = drawing.lightShare(in: first..<last + 1)
        let other = style == .dark ? light : 1 - light
        #expect(other < 0.35, "\(other) of the \(theme) screen is the other appearance's", sourceLocation: sourceLocation)
    }

    /// Light and dark end within 12 rows of each other: the screen kept its
    /// content and its layout between the two, give or take a card's shadow
    /// or the tab bar's glass edge, which ends 9 rows lower in light, while a
    /// line of text is 17 rows or more. When the drawings end further apart,
    /// the longer one ends above any shadow fading out at its end, and that
    /// end must still lie within 12 rows of the other's: on iOS 26 the tab
    /// bar's glass shadow runs on in light to the window's last row, 17 to 20
    /// rows below dark, weakening from 13 or 14 off the background to 4 or 7
    /// and narrowing as it goes, or keeping its full width on Boards (W3041).
    private func expectSameExtent(_ light: Drawing, _ dark: Drawing, sourceLocation: SourceLocation = #_sourceLocation) {
        let lightEnd = light.lastDrawnRow
        let darkEnd = dark.lastDrawnRow
        let (longer, longerEnd, shorterEnd) = lightEnd >= darkEnd ? (light, lightEnd, darkEnd) : (dark, darkEnd, lightEnd)
        let end = longerEnd - shorterEnd <= 12 ? longerEnd : longer.lastRowAboveFadingShadow(endingAt: longerEnd)
        #expect(
            abs(end - shorterEnd) <= 12,
            "light ends at row \(lightEnd), dark at \(darkEnd), the longer one above any fading shadow at \(end)",
            sourceLocation: sourceLocation
        )
    }

    /// The screen's content spreads across more than `columns` columns.
    private func expectFills(_ drawing: Drawing, past columns: Int, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let drawn = drawing.drawnColumns(in: 0..<drawing.height) else {
            Issue.record("nothing is drawn", sourceLocation: sourceLocation)
            return
        }

        #expect(
            drawn.count > columns,
            "the content spans \(drawn) of \(drawing.width), no wider than \(columns)",
            sourceLocation: sourceLocation
        )
    }

    /// The screen's content keeps to a centred column at most `widest`
    /// points wide, read above any bar pinned along the bottom.
    private func expectColumn(atMost widest: Int, in drawing: Drawing, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let columns = drawing.drawnColumns(in: 0..<drawing.height * 6 / 10) else {
            Issue.record("nothing is drawn in the column", sourceLocation: sourceLocation)
            return
        }

        let margin = (drawing.width - widest) / 2
        #expect(
            columns.lowerBound >= margin - 6 && columns.upperBound < drawing.width - margin + 6,
            "the content spans \(columns) of \(drawing.width), wider than \(widest)",
            sourceLocation: sourceLocation
        )
    }
}
