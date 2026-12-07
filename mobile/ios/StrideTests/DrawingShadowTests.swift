import Testing

/// `Drawing.lastRowAboveFadingShadow(endingAt:)` on bitmaps made here, so a
/// shadow that fades out is left out of where a drawing ends while content
/// at its end never is (W3041).
@MainActor
struct DrawingShadowTests {
    /// One painted row: its columns, and how far below the background's red,
    /// green and blue its pixels lie.
    private struct Paint {
        let columns: ClosedRange<Int>
        let off: Int
    }

    private static let width = 40
    private static let height = 60
    /// The light background, as `ScreenSnapshotTests` reads it at a corner.
    private static let background = [252, 251, 249]
    /// The content every `bitmap(_:)` makes holds above its end, in rows 10 to 19.
    private static let content = Dictionary(uniqueKeysWithValues: (10...19).map { ($0, Paint(columns: 5...34, off: 200)) })

    /// A bitmap on the background with the content and then `rows` painted.
    private func bitmap(_ rows: [Int: Paint]) throws -> Drawing {
        let painted = Self.content.merging(rows) { _, below in below }
        var pixels = [UInt8]()
        pixels.reserveCapacity(Self.width * Self.height * 4)
        for row in 0..<Self.height {
            for column in 0..<Self.width {
                let off = painted[row].map { $0.columns.contains(column) ? $0.off : 0 } ?? 0
                pixels += Self.background.map { UInt8($0 - off) } + [255]
            }
        }

        return try Drawing(pixels: pixels, width: Self.width, height: Self.height)
    }

    /// Rows 20 to 39, each `paint(step)` for its step 0 to 19 down from row 20.
    private func strip(_ paint: (Int) -> Paint) -> [Int: Paint] {
        Dictionary(uniqueKeysWithValues: (0...19).map { (20 + $0, paint($0)) })
    }

    private func end(of drawing: Drawing) -> Int {
        drawing.lastRowAboveFadingShadow(endingAt: drawing.lastDrawnRow)
    }

    @Test("a shadow that weakens and narrows to the end is left out")
    func fadingShadowIsLeftOut() throws {
        let shadow = strip { Paint(columns: (5 + $0 / 2)...(34 - $0 / 2), off: 13 - $0 / 2) }

        #expect(try end(of: bitmap(shadow)) == 19)
    }

    @Test("a shadow that keeps its width as it weakens is left out")
    func fullWidthFadingShadowIsLeftOut() throws {
        let shadow = strip { Paint(columns: 0...39, off: 14 - $0 * 7 / 19) }

        #expect(try end(of: bitmap(shadow)) == 19)
    }

    @Test("a shadow that fades into rows too faint to span columns is left out")
    func shadowFadingToAlmostNothingIsLeftOut() throws {
        // Rows 38 and 39 reach 2 and 1 off, so none of their pixels is more
        // than 2 off and they span no columns.
        let shadow = strip { Paint(columns: (5 + $0 / 2)...(34 - $0 / 2), off: 13 - $0 * 12 / 19) }

        #expect(try end(of: bitmap(shadow)) == 19)
    }

    @Test(
        "a shadow's rows reach at most 16 off",
        arguments: [(topOff: 16, end: 19), (topOff: 17, end: 20)]
    )
    func shadowCeiling(topOff: Int, end expected: Int) throws {
        // Rows 21 to 39 fade from 16 to 4 off under row 20 at `topOff`.
        let shadow = strip { Paint(columns: (5 + $0 / 2)...(34 - $0 / 2), off: $0 == 0 ? topOff : 16 - $0 * 12 / 19) }

        #expect(try end(of: bitmap(shadow)) == expected)
    }

    @Test("a faint bar that keeps its strength is content")
    func faintBarIsContent() throws {
        let bar = strip { _ in Paint(columns: 5...34, off: 8) }

        #expect(try end(of: bitmap(bar)) == 39)
    }

    @Test("a strip that strengthens as it goes down is content")
    func strengtheningStripIsContent() throws {
        let strengthening = strip { Paint(columns: 5...34, off: 4 + $0 / 2) }

        #expect(try end(of: bitmap(strengthening)) == 39)
    }

    @Test("a strip that strengthens under a faint top row is content")
    func strengtheningUnderAFaintTopIsContent() throws {
        // Row 20 reaches 16 off, and rows 21 to 39 strengthen from 4 to 8: a
        // walk that let a row above be fainter would reach row 20 and, at 8
        // against 16, take the strip for a fade.
        let faintTop = strip { Paint(columns: 5...34, off: $0 == 0 ? 16 : 4 + ($0 - 1) * 4 / 18) }

        #expect(try end(of: bitmap(faintTop)) == 39)
    }

    @Test("a strip that widens as it goes down is content")
    func wideningStripIsContent() throws {
        let widening = strip { Paint(columns: (14 - $0 / 2)...(25 + $0 / 2), off: 13 - $0 / 2) }

        #expect(try end(of: bitmap(widening)) == 39)
    }

    @Test("only the faint end of a strong fade is left out")
    func strongFadeKeepsItsStrongRows() throws {
        let fade = strip { Paint(columns: 5...34, off: 60 - $0 * 3) }

        // Rows 35 to 39 reach 15 to 3 off; row 34 reaches 18, past 16.
        #expect(try end(of: bitmap(fade)) == 34)
    }

    @Test("a drawing with nothing drawn has no end")
    func emptyDrawingHasNoEnd() throws {
        let pixels: [UInt8] = (0..<Self.width * Self.height).flatMap { _ in Self.background.map { UInt8($0) } + [255] }

        #expect(try end(of: Drawing(pixels: pixels, width: Self.width, height: Self.height)) == -1)
    }
}
