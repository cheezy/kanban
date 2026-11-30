import SwiftUI

/// The number of decisions waiting, in the locale's digits, at a size that
/// keeps its digits the same width as the count changes.
struct DecisionsWidgetCount: View {
    let text: String
    let style: StrideTextStyle

    var body: some View {
        Text(verbatim: text)
            .textStyle(style)
            .fontWeight(.semibold)
            .monospacedDigit()
            .foregroundStyle(ColorToken.ink.color)
            .accessibilityIdentifier("widget-count")
    }
}
