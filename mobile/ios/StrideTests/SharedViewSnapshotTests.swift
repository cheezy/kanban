import SwiftUI
import Testing
import UIKit

@testable import Stride

/// The shared views drawn in both appearances and at the default and largest
/// text sizes. CI runs this suite on both the iPhone and the iPad, as it does
/// `SnapshotTests`.
@MainActor
@Suite(.serialized)
struct SharedViewSnapshotTests {
    private static let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
    private static let english = Locale(identifier: "en")
    private static let german = Locale(identifier: "de")

    /// The samples that hold text, and so grow with the text size. A progress
    /// bar is a fixed 8 points high.
    private static let withText = SharedViewSamples.allCases.filter { $0 != .progress }

    @Test("each shared view in light and dark at default and largest text", arguments: SharedViewSamples.allCases)
    func lightAndDark(sample: SharedViewSamples) throws {
        let light = try Self.drawing(sample, in: .light)
        let dark = try Self.drawing(sample, in: .dark)
        let lightLargest = try Self.drawing(sample, in: .light, textSize: Self.largest)
        let darkLargest = try Self.drawing(sample, in: .dark, textSize: Self.largest)

        for drawing in [light, lightLargest] {
            #expect(drawing.corner == [255, 255, 255])
            #expect(drawing.drawnRows > 0)
            #expect(drawing.drawnWidth <= Self.widthInMargins(390))
            #expect(drawing.lastDrawnRow < Self.height - 1, "\(sample) runs off the bottom")
        }
        for drawing in [dark, darkLargest] {
            #expect(drawing.corner == [0, 0, 0])
            #expect(drawing.drawnRows > 0)
            #expect(drawing.drawnWidth <= Self.widthInMargins(390))
            #expect(drawing.lastDrawnRow < Self.height - 1, "\(sample) runs off the bottom")
        }
        #expect(light.pixels != dark.pixels)

        if Self.withText.contains(sample) {
            #expect(light.darkest < 120, "\(sample) has no dark text in light mode")
            #expect(dark.lightest > 140, "\(sample) has no light text in dark mode")
            #expect(lightLargest.drawnRows > light.drawnRows, "\(sample) does not grow with the text size")
            #expect(darkLargest.drawnRows > dark.drawnRows, "\(sample) does not grow with the text size")
        }
    }

    @Test("a long German label wraps without clipping", arguments: [SharedViewSamples.decision, .verdicts, .offline, .diff])
    func germanWraps(sample: SharedViewSamples) throws {
        let narrow = try Self.drawing(sample, textSize: Self.largest, locale: Self.german, width: 320)
        let wide = try Self.drawing(sample, textSize: Self.largest, locale: Self.german, width: 900)
        let english = try Self.drawing(sample, textSize: Self.largest, locale: Self.english, width: 320)

        // Text that wrapped takes more rows in the narrow width, where text
        // cut short with an ellipsis would take the same.
        #expect(narrow.drawnRows > wide.drawnRows)
        #expect(narrow.drawnWidth <= Self.widthInMargins(320))
        #expect(narrow.lastDrawnRow < Self.height - 1, "\(sample) runs off the bottom")
        if sample != .diff {
            #expect(narrow.pixels != english.pixels)
        }
    }

    // MARK: Signal lights

    /// Where a shape is filled and where it is bare, in the design's square
    /// of ten units, so no light can be told from another by colour alone.
    @Test(
        "each signal shape fills its own part of the square",
        arguments: [
            (.diamond, [(5, 5), (5, 1.5), (1.5, 5)], [(1.5, 1.5), (8.5, 8.5)]),
            (.cross, [(5, 5), (2, 2), (8, 2), (2, 8), (8, 8)], [(5, 2), (2, 5), (8, 5), (5, 8)]),
            (.ring, [(1.5, 5), (8.5, 5), (5, 1.5), (5, 8.5)], [(5, 5), (3.5, 5), (6.5, 5), (1, 1)]),
            (.halfDisc, [(3.5, 5), (8.5, 5), (5, 1.5), (5, 8.5)], [(6.5, 5), (1, 1), (9, 9)]),
            (.disc, [(5, 5), (3.5, 5), (6.5, 5), (8.5, 5)], [(1, 1), (9, 9)]),
        ] as [(SignalShape, [(Double, Double)], [(Double, Double)])]
    )
    func signalShapes(shape: SignalShape, filled: [(Double, Double)], bare: [(Double, Double)]) throws {
        let view = shape
            .fill(Color.black, style: FillStyle(eoFill: true))
            .frame(width: 200, height: 200)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea()
        let drawing = try Drawing(of: view, width: 390, height: 400)
        // A patch of 4 points about each place, off the shape's own edges.
        let isInked = { (x: Double, y: Double) in
            let (column, row) = (Int(x * 20), Int(y * 20))
            return drawing.count(where: { $0[0] < 128 }, in: row - 2..<row + 2, columns: column - 2..<column + 2) == 16
        }

        #expect(filled.filter { isInked($0.0, $0.1) == false }.isEmpty)
        #expect(bare.filter { isInked($0.0, $0.1) }.isEmpty)
    }

    @Test("a wrapped pill's corners stay clear of its words")
    func wrappedPillCorners() throws {
        func corner(width: CGFloat) throws -> (fill: Int, rows: Int) {
            let pill = StatusPill(.agentSignalWaiting, tone: .ready, shape: .diamond, hyphenates: true)
                .frame(width: width, alignment: .leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .environment(\.locale, Self.german)
                .ignoresSafeArea()
            let drawing = try Drawing(of: pill, textSize: Self.largest, width: 390, height: 600)
            let fill = ColorToken.stReadySoft.rgb(in: .light)
            let isFill = { (pixel: [UInt8]) in zip(pixel, fill).allSatisfy { abs(Int($0) - Int($1)) <= 3 } }

            // The place where a capsule two lines high is still bare.
            return (drawing.count(where: isFill, in: 8..<12, columns: 8..<12), drawing.rows(where: isFill).count)
        }
        let wrapped = try corner(width: 260)
        let oneLine = try corner(width: 390)

        #expect(wrapped.rows > oneLine.rows * 3 / 2, "the pill did not wrap: \(wrapped.rows) rows against \(oneLine.rows)")
        #expect(wrapped.fill == 16)
    }

    /// A disabled nav button or chip draws its label in full ink-3, as a plain
    /// ink-3 `Text` does, never faded: `.plain` fades a disabled label below
    /// 4.5:1, which the accessibility audit fails (W2800).
    @Test("a disabled nav button and chip read in ink-3, never faded", arguments: [UIUserInterfaceStyle.light, .dark])
    func disabledButtonsReadInInk3(style: UIUserInterfaceStyle) throws {
        let send = Text(.nowReplySend)
        let chip = Text(.reviewChangesAddFinding(section: "Patterns"))

        let navOff = try Self.drawing(Button {} label: { send }.buttonStyle(NavButtonStyle(weight: .semibold)).disabled(true), in: style)
        let navOn = try Self.drawing(Button {} label: { send }.buttonStyle(NavButtonStyle(weight: .semibold)), in: style)
        let navInk3 = try Self.drawing(
            send.textStyle(.headline).fontWeight(.semibold).foregroundStyle(ColorToken.ink3.color).frame(minWidth: 44, minHeight: 44),
            in: style
        )
        let chipOff = try Self.drawing(Button {} label: { chip }.buttonStyle(ChipButtonStyle()).disabled(true), in: style)
        let chipOn = try Self.drawing(Button {} label: { chip }.buttonStyle(ChipButtonStyle()), in: style)
        let chipInk3 = try Self.drawing(
            chip.textStyle(.footnote).foregroundStyle(ColorToken.ink3.color)
                .padding(.horizontal, 12).frame(minHeight: 32)
                .background(ColorToken.surface.color, in: Capsule())
                .overlay { Capsule().strokeBorder(ColorToken.line.color, lineWidth: 1) }
                .padding(.vertical, 6),
            in: style
        )

        // The text's strongest pixel: the darkest in light, the lightest in dark.
        func ink(_ drawing: Drawing) -> Int {
            Int(style == .dark ? drawing.lightest : drawing.darkest)
        }
        #expect(abs(ink(navOff) - ink(navInk3)) <= 4, "a disabled nav button is faded: \(ink(navOff)) against \(ink(navInk3))")
        #expect(abs(ink(chipOff) - ink(chipInk3)) <= 4, "a disabled chip is faded: \(ink(chipOff)) against \(ink(chipInk3))")
        #expect(navOn.pixels != navOff.pixels, "a nav button looks the same on and off")
        #expect(chipOn.pixels != chipOff.pixels, "a chip looks the same on and off")
    }

    /// A view with the screen's 16-point margins, from the top of the window.
    private static func drawing(_ view: some View, in style: UIUserInterfaceStyle) throws -> Drawing {
        let framed = view
            .padding(16)
            .frame(width: 390, height: 200, alignment: .topLeading)
            .environment(\.locale, english)

        return try Drawing(of: framed, in: style, width: 390, height: 200)
    }

    /// The window's height: tall enough for the samples at the largest text in
    /// a narrow width, and under the 8192-pixel limit at 3x, beyond which
    /// `drawHierarchy` draws nothing.
    private static let height = 2_700

    /// The width inside the 16-point margins, and the 5 points a card's shadow
    /// reaches past its edge on each side.
    private static func widthInMargins(_ width: Int) -> Int {
        width - 32 + 10
    }

    // MARK: The widget

    /// The widget's content inside its margins on the smallest phone the app
    /// runs on, an iPhone SE: 148 points small and 321 by 148 medium, less
    /// 16 points of margin on each side.
    private static let smallWidget = CGSize(width: 116, height: 116)
    private static let mediumWidget = CGSize(width: 289, height: 116)
    /// How far from the window's corner a widget is drawn, so a face that
    /// spills past its edges draws where the test sees it.
    private static let widgetInset = 40

    @Test(
        "each widget face fits the smallest widget in German, at the largest text it allows and past it",
        arguments: [
            DecisionsWidgetSamples.waiting,
            DecisionsWidgetSamples.stale,
            DecisionsWidgetSamples.empty,
            DecisionsWidgetContent.signedOut,
            DecisionsWidgetContent.notLoaded,
            DecisionsWidgetContent.unavailable
        ]
    )
    func widgetFits(content: DecisionsWidgetContent) throws {
        // The accessibility size draws at the widget's cap, so it must fit too.
        for medium in [false, true] {
            for textSize in [UIContentSizeCategory.extraExtraLarge, .accessibilityExtraExtraExtraLarge] {
                let size = medium ? Self.mediumWidget : Self.smallWidget
                let drawing = try Self.widget(content, medium: medium, size: size, textSize: textSize, locale: Self.german)
                let columns = drawing.columns { $0 != drawing.corner }
                let inset = Self.widgetInset

                #expect(drawing.firstDrawnRow >= inset, "\(content.state) spills over the top")
                #expect(drawing.lastDrawnRow < inset + Int(size.height), "\(content.state) spills over the bottom")
                #expect((columns.first ?? inset) >= inset)
                #expect((columns.last ?? inset) < inset + Int(size.width), "\(content.state) spills over the side")
            }
        }
    }

    @Test("the widget follows the light and dark appearance")
    func widgetAppearance() throws {
        for medium in [false, true] {
            let size = medium ? CGSize(width: 332, height: 138) : CGSize(width: 138, height: 138)
            let light = try Self.widget(DecisionsWidgetSamples.waiting, medium: medium, size: size, in: .light)
            let dark = try Self.widget(DecisionsWidgetSamples.waiting, medium: medium, size: size, in: .dark)

            // Dark ink on a light face, and light ink on a dark one.
            #expect(light.darkest < 100)
            #expect(dark.lightest > 200)
            #expect(light.pixels != dark.pixels)
        }

        // The count on its own, since the title's ink alone would pass the
        // checks above.
        let lightCount = try Self.drawing(DecisionsWidgetCount(text: "4", style: .largeTitle), in: .light)
        let darkCount = try Self.drawing(DecisionsWidgetCount(text: "4", style: .largeTitle), in: .dark)
        #expect(lightCount.darkest < 100, "the count is not dark in light mode")
        #expect(darkCount.lightest > 200, "the count is not light in dark mode")
    }

    private static func widget(
        _ content: DecisionsWidgetContent,
        medium: Bool,
        size: CGSize,
        in style: UIUserInterfaceStyle = .light,
        textSize: UIContentSizeCategory = .large,
        locale: Locale = english
    ) throws -> Drawing {
        let view = DecisionsWidgetFace(content: content, size: medium ? .medium : .small)
            .frame(width: size.width, height: size.height)
            .background(ColorToken.surface.color)
            .padding(.leading, CGFloat(widgetInset))
            .padding(.top, CGFloat(widgetInset))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea()
            .environment(\.locale, locale)

        return try Drawing(of: view, in: style, textSize: textSize, width: 400, height: 260)
    }

    /// The sample with the screen's 16-point margins, from the top of a window
    /// tall enough for the largest text.
    private static func drawing(
        _ sample: SharedViewSamples,
        in style: UIUserInterfaceStyle = .light,
        textSize: UIContentSizeCategory = .large,
        locale: Locale = english,
        width: Int = 390
    ) throws -> Drawing {
        let view = sample.view
            .padding(16)
            .frame(width: CGFloat(width))
            .frame(maxHeight: .infinity, alignment: .top)
            .environment(\.locale, locale)

        return try Drawing(of: view, in: style, textSize: textSize, width: width, height: Self.height)
    }
}
