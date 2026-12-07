import SwiftUI
import Testing
import UIKit

/// A view drawn into a bitmap, from a window of the app that hosts the tests.
@MainActor
struct Drawing {
    let pixels: [UInt8]
    /// The bitmap's width, one pixel to a point.
    let width: Int
    /// The bitmap's height, one pixel to a point.
    let height: Int

    init(
        of view: some View,
        in style: UIUserInterfaceStyle = .light,
        textSize: UIContentSizeCategory = .large,
        sizeClass: UIUserInterfaceSizeClass? = nil,
        width: Int = 390,
        height: Int = 844
    ) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.overrideUserInterfaceStyle = style
        window.traitOverrides.preferredContentSizeCategory = textSize
        // A window's width does not set its size class: a phone's stays
        // compact however wide the window, so a drawing that needs the
        // sidebar or a phone's column says which (W2820).
        if let sizeClass {
            window.traitOverrides.horizontalSizeClass = sizeClass
        }
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        // A bitmap context's origin is its bottom left, and UIKit draws from
        // the top down, so without the flip the rows run from the bottom of
        // the window up (W2797).
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        try #require(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))

        let bitmap = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        pixels = Array(UnsafeBufferPointer(start: bitmap, count: width * height * 4))
        self.width = width
        self.height = height
    }

    /// A bitmap a test makes itself, four bytes to a pixel from the top left,
    /// to pin what a helper reads without drawing a view (W3041).
    init(pixels: [UInt8], width: Int, height: Int, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try #require(pixels.count == width * height * 4, "four bytes to each pixel", sourceLocation: sourceLocation)
        self.pixels = pixels
        self.width = width
        self.height = height
    }

    /// The red, green and blue of the top left corner, where no view draws.
    var corner: [UInt8] { pixel(x: 0, y: 0) }

    /// The top right corner's, which shows a screen's background where a
    /// sidebar fills the top left (W2820).
    var trailingCorner: [UInt8] { pixel(x: width - 1, y: 0) }

    /// The darkest and lightest green.
    var darkest: UInt8 { greens.min() ?? 255 }
    var lightest: UInt8 { greens.max() ?? 0 }

    /// How many rows hold a pixel that differs from the corner.
    var drawnRows: Int {
        (0..<height).count(where: rowIsDrawn)
    }

    /// The first row that holds such a pixel, or -1 when none does.
    var firstDrawnRow: Int {
        (0..<height).first(where: rowIsDrawn) ?? -1
    }

    /// The last row that holds such a pixel, or -1 when none does.
    var lastDrawnRow: Int {
        (0..<height).last(where: rowIsDrawn) ?? -1
    }

    /// The last row above a shadow that fades out at `end`, the drawing's
    /// last drawn row, or `end` itself when no such shadow ends there. The
    /// shadow is the run of rows up from `end` in which each row above
    /// reaches at least as far from the corner's colour as the row below,
    /// reaches no more than 16 off, and spans at least the row below's
    /// columns of pixels more than 2 off. It counts only when it fades: its
    /// last row reaches at most half as far as its first. A shadow weakens
    /// as it goes down, narrowing or keeping its width, while text, a bar or
    /// a fill keeps its strength, strengthens or widens going down, or
    /// passes 16. On iOS 26 the tab bar's glass shadow runs, in light, from
    /// 13 or 14 off under the bar to 4 or 7 at the window's last row.
    /// Read in place, a row at a time, since a screen is a million pixels
    /// (W3041).
    func lastRowAboveFadingShadow(endingAt end: Int) -> Int {
        guard end >= 0 else { return end }

        let last = shade(ofRow: end)
        var row = end
        var top = last
        while row > 0 {
            let above = shade(ofRow: row - 1)
            guard above.strongest >= top.strongest, above.strongest <= 16, covers(above.columns, top.columns) else { break }
            row -= 1
            top = above
        }

        return last.strongest * 2 <= top.strongest ? row - 1 : end
    }

    /// The darkest green in `rows`, such as one line of text.
    func darkest(in rows: Range<Int>) -> UInt8 {
        let clamped = rows.clamped(to: 0..<height)

        return clamped.flatMap { row in (0..<width).map { pixel(x: $0, y: row)[1] } }.min() ?? 255
    }

    /// The width from the first to the last column that holds such a pixel.
    var drawnWidth: Int {
        let columns = (0..<width).filter { column in
            (0..<height).contains { isDrawn(x: column, y: $0) }
        }
        guard let first = columns.first, let last = columns.last else { return 0 }

        return last - first + 1
    }

    /// The first and last column that hold such a pixel within `rows`, or nil
    /// when none does, such as how far a screen's content reaches toward the
    /// window's edges. It reads the bitmap in place, since a whole screen is
    /// a million pixels (W2820).
    func drawnColumns(in rows: Range<Int>) -> ClosedRange<Int>? {
        let rows = rows.clamped(to: 0..<height)
        let drawn = { (column: Int) in rows.contains { isDrawn(x: column, y: $0) } }
        guard let first = (0..<width).first(where: drawn), let last = (0..<width).last(where: drawn) else {
            return nil
        }

        return first...last
    }

    /// How many bands of rows inside a filled shape, such as a verdict tile,
    /// hold its ink, one band per line of text or icon set one above another.
    /// The shape is the run of rows whose pixel at `x` matches the one at
    /// (`x`, `y`), a point on its fill left of its content; a row holds ink
    /// when a pixel right of `x + 8` differs from the fill.
    /// A point that is not on a shape, where the pixel matches the corner,
    /// counts none, so a point that misses the shape fails its test rather
    /// than counting the whole column.
    func inkBands(x: Int, y: Int) -> Int {
        let fill = pixel(x: x, y: y)
        guard fill != corner else { return 0 }

        let isFill = { (column: Int, row: Int) in
            zip(pixel(x: column, y: row), fill).allSatisfy { abs(Int($0) - Int($1)) <= 24 }
        }
        let top = (0...y).reversed().first { !isFill(x, $0) }.map { $0 + 1 } ?? 0
        let bottom = (y..<height).first { !isFill(x, $0) } ?? height
        let inked = (top..<bottom).map { row in
            (x + 8..<width - x).contains { !isFill($0, row) }
        }

        return zip([false] + inked, inked).count { !$0 && $1 }
    }

    /// The rows that hold at least `count` pixels `matches` picks by their
    /// red, green and blue, from the top down, such as the rows a switch's
    /// orange track spans; a count above one passes over the edges of text
    /// drawn in a shape's colour (W2814).
    func rows(where matches: ([UInt8]) -> Bool, atLeast count: Int = 1) -> [Int] {
        (0..<height).filter { row in (0..<width).count { matches(pixel(x: $0, y: row)) } >= count }
    }

    /// The rows that hold a pixel `matches` picks within `columns`, from the
    /// top, such as a tile's name beside a mark centred across its lines
    /// (W2972).
    func rows(where matches: ([UInt8]) -> Bool, inColumns columns: Range<Int>) -> [Int] {
        let clamped = columns.clamped(to: 0..<width)

        return (0..<height).filter { row in clamped.contains { matches(pixel(x: $0, y: row)) } }
    }

    /// The columns that hold at least `count` pixels `matches` picks, from
    /// the left, such as where a time picker's pill starts across a row
    /// (W2814).
    func columns(where matches: ([UInt8]) -> Bool, atLeast count: Int = 1) -> [Int] {
        (0..<width).filter { column in (0..<height).count { matches(pixel(x: column, y: $0)) } >= count }
    }

    /// The columns that hold a pixel `matches` picks within `rows`, such as
    /// one line of text, from the left (W2972).
    func columns(where matches: ([UInt8]) -> Bool, in rows: Range<Int>) -> [Int] {
        let clamped = rows.clamped(to: 0..<height)

        return (0..<width).filter { column in clamped.contains { matches(pixel(x: column, y: $0)) } }
    }

    /// The rows within `rows` where the pixel in `column` is one `matches`
    /// picks, from the top, such as how tall the last mark on a line of text
    /// is: a hyphen is a short bar, a letter's stem is not (W2972).
    func rows(where matches: ([UInt8]) -> Bool, in rows: Range<Int>, column: Int) -> [Int] {
        guard (0..<width).contains(column) else { return [] }

        return rows.clamped(to: 0..<height).filter { matches(pixel(x: column, y: $0)) }
    }

    /// How many pixels `matches` picks within `rows` and `columns`, such as
    /// how much of a note is drawn past its ink toward the next one (lighter
    /// in dark, darker in light): a count
    /// passes over a glyph's anti-aliased edge pixels, which a single pixel's
    /// extreme does not (W2970).
    func count(where matches: ([UInt8]) -> Bool, in rows: Range<Int>, columns: Range<Int>) -> Int {
        let rows = rows.clamped(to: 0..<height)
        let columns = columns.clamped(to: 0..<width)

        return rows.reduce(0) { total, row in total + columns.count { matches(pixel(x: $0, y: row)) } }
    }

    /// The share of the pixels in `rows` whose green is above the middle,
    /// from 0 to 1, such as how much of a dark screen a light surface
    /// covers. It reads the bitmap in place (W2820).
    func lightShare(in rows: Range<Int>) -> Double {
        let rows = rows.clamped(to: 0..<height)
        guard !rows.isEmpty else { return 0 }

        let light = stride(from: rows.lowerBound * width * 4 + 1, to: rows.upperBound * width * 4, by: 4)
            .count { pixels[$0] > 127 }

        return Double(light) / Double(rows.count * width)
    }

    private var greens: [UInt8] {
        stride(from: 1, to: pixels.count, by: 4).map { pixels[$0] }
    }

    /// How far a row's pixels reach from the corner's colour at most, in
    /// any of red, green or blue, and the columns of those more than 2 off.
    private func shade(ofRow row: Int) -> (strongest: Int, columns: ClosedRange<Int>?) {
        var strongest = 0
        var first: Int?
        var last = 0
        for column in 0..<width {
            let start = (row * width + column) * 4
            let off = max(
                abs(Int(pixels[start]) - Int(pixels[0])),
                abs(Int(pixels[start + 1]) - Int(pixels[1])),
                abs(Int(pixels[start + 2]) - Int(pixels[2]))
            )
            strongest = max(strongest, off)
            if off > 2 {
                first = first ?? column
                last = column
            }
        }

        return (strongest, first.map { $0...last })
    }

    /// Whether `outer` holds every column of `inner`; no columns fit in any.
    private func covers(_ outer: ClosedRange<Int>?, _ inner: ClosedRange<Int>?) -> Bool {
        guard let inner else { return true }
        guard let outer else { return false }

        return outer.lowerBound <= inner.lowerBound && inner.upperBound <= outer.upperBound
    }

    private func rowIsDrawn(_ row: Int) -> Bool {
        (0..<width).contains { isDrawn(x: $0, y: row) }
    }

    /// Whether the pixel's red, green or blue differs from the corner's,
    /// compared in place so a tall drawing scans quickly.
    private func isDrawn(x: Int, y: Int) -> Bool {
        let start = (y * width + x) * 4

        return pixels[start] != pixels[0] || pixels[start + 1] != pixels[1] || pixels[start + 2] != pixels[2]
    }

    private func pixel(x: Int, y: Int) -> [UInt8] {
        let start = (y * width + x) * 4

        return Array(pixels[start..<start + 3])
    }
}
