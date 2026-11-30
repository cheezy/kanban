import SwiftUI

/// One row of the medium widget: the kind's dot, the identifier and the
/// kind with how many tasks it holds up, as "W2701 Review · holds up 3".
struct DecisionsWidgetRowView: View {
    @Environment(\.locale) private var locale

    @ScaledMetric(relativeTo: .footnote) private var dotSide = 7

    let row: DecisionsWidgetRow

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(row.dot.color)
                .frame(width: dotSide, height: dotSide)
                .accessibilityHidden(true)

            if let identifier = row.identifier {
                DecisionIdentifier(identifier: identifier)
            }

            Text(verbatim: row.phrase(in: locale))
                .textStyle(.footnote)
                .foregroundStyle(ColorToken.ink2.color)
                // A widget has a fixed height, so a long phrase ends in an
                // ellipsis rather than pushing the rows out of it.
                .lineLimit(1) // lesson-ok: a widget cannot grow to fit wrapped text

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
