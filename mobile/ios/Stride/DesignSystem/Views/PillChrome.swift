import SwiftUI

/// The rounded box of a pill or a chip: a capsule while it is at most 36
/// points high, and corners of 18 points on a taller one, wrapped or at the
/// larger accessibility sizes, so they stay clear of its first and last
/// letters. A `roomy` one has the 1.1 design's wider sides at the
/// accessibility sizes (the Agents 1.1 board, W3438).
struct PillChrome: ViewModifier {
    private static let corner: CGFloat = 18

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ScaledMetric(relativeTo: .footnote) private var minHeight = 20

    let fill: Color
    let outline: Color
    let isRoomy: Bool

    func body(content: Content) -> some View {
        let isWide = isRoomy && dynamicTypeSize.isAccessibilitySize

        content
            .padding(.horizontal, isWide ? 12 : 7)
            .padding(.vertical, isWide ? 3 : 0)
            .frame(minHeight: minHeight)
            .background(fill, in: .rect(cornerRadius: Self.corner))
            .overlay { RoundedRectangle(cornerRadius: Self.corner).strokeBorder(outline, lineWidth: 1) }
    }
}

extension View {
    /// Puts a pill's words on `fill`, inside an `outline` when it has one.
    func pillChrome(fill: Color = .clear, outline: Color = .clear, isRoomy: Bool = false) -> some View {
        modifier(PillChrome(fill: fill, outline: outline, isRoomy: isRoomy))
    }
}
