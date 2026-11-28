import SwiftUI

/// A card's first label: its name in its colour's ink on the colour's soft
/// fill, with the design's hairline border.
struct BoardLabelChip: View {
    @ScaledMetric(relativeTo: .footnote) private var minHeight = 20

    let label: BoardCardContent.Label

    var body: some View {
        Text(verbatim: label.name)
            .textStyle(.footnote)
            .fontWeight(.medium)
            // A long name wraps rather than losing its end.
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(label.color.ink.color)
            .padding(.horizontal, 7)
            .frame(minHeight: minHeight)
            .background(label.color.soft.color, in: Capsule())
            .overlay { Capsule().strokeBorder(ColorToken.line.color, lineWidth: 1) }
            .accessibilityIdentifier("board-card-label")
    }
}
