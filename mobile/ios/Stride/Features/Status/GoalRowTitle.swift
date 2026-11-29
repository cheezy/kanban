import SwiftUI

/// The first line of a goal row on the Target screen and the Goals list: the
/// identifier, the title and a Hook failed or Done pill, or the done
/// fraction. It puts one over the other at the accessibility sizes, so a long
/// title never squeezes the pill.
struct GoalRowTitle: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let row: TargetGoalRow

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        layout {
            Text(verbatim: row.card.identifier)
                .textStyle(.code)
                .foregroundStyle(ColorToken.ink3.color)
            Text(verbatim: row.card.title)
                .textStyle(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
            if let badge = row.badge {
                StatusPill(badge.label, tone: badge.tone)
                    .accessibilityIdentifier("goal-row-badge")
            } else {
                // The bar reads the counts in full, so VoiceOver skips the fraction.
                Text(verbatim: row.fraction(in: locale))
                    .textStyle(.code)
                    .foregroundStyle(ColorToken.ink2.color)
                    .accessibilityHidden(true)
            }
        }
    }
}
