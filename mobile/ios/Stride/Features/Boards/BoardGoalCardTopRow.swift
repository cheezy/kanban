import SwiftUI

/// The goal card's first line (W3033): "GOAL G88" and the goal's done of
/// total ("2/7") at the far end, stacked at the accessibility sizes so
/// neither is cut. The card reads them to VoiceOver in its own label.
struct BoardGoalCardTopRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    let identifier: String
    let fraction: String

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))

        layout {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(.goalTitle)
                    .textStyle(.label)
                Text(verbatim: identifier)
                    .textStyle(.code)
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            Text(verbatim: fraction)
                .textStyle(.code)
                .accessibilityIdentifier("board-goal-fraction")
        }
        // Stacked, the row is only as wide as "GOAL G88": keep it at the
        // leading edge wherever it is placed.
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(ColorToken.strideVioletInk.color)
    }
}
