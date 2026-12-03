import XCTest

/// An element's screenshot as red, green and blue pixels, top row first, to
/// tell how an element lays out parts it hides from XCUI, such as a file row
/// read as one element (D490) or a sidebar row's icon and title (D491).
struct ElementPixels {
    let width: Int
    let height: Int
    /// Pixels per point, so a distance in points can be read in pixels.
    let scale: Double
    private let pixels: [UInt8]
    /// The lightness of the top trailing corner, the row's own background,
    /// read once for `isNeutralInk`.
    private let backgroundLightness: Int

    @MainActor
    init(of element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) throws {
        let image = try XCTUnwrap(element.screenshot().image.cgImage, "no screenshot", file: file, line: line)
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            // Drawn into a bitmap context, an image's top row is the
            // buffer's first.
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else {
            throw ElementPixelsError.unreadable
        }

        let upright = Self.upright(
            pixels, width: width, height: height, frame: element.frame, orientation: XCUIDevice.shared.orientation
        )
        self.width = upright.width
        self.height = upright.height
        self.scale = Double(upright.width) / max(element.frame.width, 1)
        self.pixels = upright.pixels
        let corner = (upright.width - 1) * 4
        self.backgroundLightness = (Int(upright.pixels[corner]) + Int(upright.pixels[corner + 1]) + Int(upright.pixels[corner + 2])) / 3
    }

    /// The screenshot turned the way the app draws it. On the iOS 27.2 iPad
    /// (A16) laid on its side (`.landscapeLeft`), an element's screenshot
    /// once came back in the screen's upright frame, its rows the row's
    /// columns: a file row's flag read as rows 35..<127 and its path as
    /// starting at row 21, beside it (W2974). A screenshot whose shape is the
    /// element's turned a quarter is turned back, the app's top being the
    /// screen's right edge lying left and its left edge lying right.
    private static func upright(
        _ pixels: [UInt8], width: Int, height: Int, frame: CGRect, orientation: UIDeviceOrientation
    ) -> (pixels: [UInt8], width: Int, height: Int) {
        let wide = frame.width > frame.height * 1.2
        let tall = frame.height > frame.width * 1.2
        let turned = (wide && height > width) || (tall && width > height)
        guard turned, orientation == .landscapeLeft || orientation == .landscapeRight else {
            return (pixels, width, height)
        }

        var turnedPixels = [UInt8](repeating: 0, count: pixels.count)
        // Upright, the picture is `height` pixels wide and `width` tall.
        for y in 0..<width {
            for x in 0..<height {
                let source = orientation == .landscapeLeft
                    ? (width - 1 - y) + x * width
                    : y + (height - 1 - x) * width
                let target = (y * height + x) * 4
                turnedPixels.replaceSubrange(target..<target + 4, with: pixels[source * 4..<source * 4 + 4])
            }
        }
        return (turnedPixels, height, width)
    }

    /// The screenshot could not be drawn into a buffer to read.
    enum ElementPixelsError: Error {
        case unreadable
    }

    func pixel(x: Int, y: Int) -> [UInt8] {
        let start = (y * width + x) * 4
        return Array(pixels[start..<start + 3])
    }

    /// The rows, top first, holding a pixel that matches in `columns`.
    func rows(where matches: ([UInt8]) -> Bool, inColumns columns: Range<Int>? = nil) -> [Int] {
        let columns = columns ?? 0..<width
        return (0..<height).filter { y in columns.contains { matches(pixel(x: $0, y: y)) } }
    }

    /// The columns, left first, holding a pixel that matches in `rows`.
    func columns(where matches: ([UInt8]) -> Bool, in rows: Range<Int>) -> [Int] {
        (0..<width).filter { x in rows.contains { matches(pixel(x: x, y: $0)) } }
    }

    /// Runs of rows, joining gaps of up to `gap` rows.
    static func bands(_ rows: [Int], joiningGapsUpTo gap: Int) -> [Range<Int>] {
        rows.reduce(into: []) { bands, row in
            if let last = bands.last, row - last.upperBound <= gap {
                bands[bands.count - 1] = last.lowerBound..<row + 1
            } else {
                bands.append(row..<row + 1)
            }
        }
    }

    /// Ink with no hue, such as `ink` or `ink-2`, far from the element's
    /// background, read at its top trailing corner: a path or a title in
    /// either appearance, but not the red flag or an orange selection bar.
    func isNeutralInk(_ pixel: [UInt8]) -> Bool {
        let channels = pixel.map(Int.init)
        let spread = (channels.max() ?? 0) - (channels.min() ?? 0)
        let lightness = channels.reduce(0, +) / 3
        return spread < 40 && abs(lightness - backgroundLightness) > 100
    }

    /// Red ink, as either appearance draws `st-blocked` (#a9000c light,
    /// #ff827b dark), the flag pill's text and a file's removed lines.
    static func isRedInk(_ pixel: [UInt8]) -> Bool {
        Int(pixel[0]) - Int(pixel[1]) > 80 && Int(pixel[0]) - Int(pixel[2]) > 80
    }
}
