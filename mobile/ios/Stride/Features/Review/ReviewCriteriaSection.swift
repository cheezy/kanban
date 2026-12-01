import SwiftUI

/// "Acceptance criteria" on the iPad workspace's spec pane (design
/// TabletReview): how many the reviewer marked met, then each criterion on
/// its own line with a check, a cross or a dash. VoiceOver reads each line's
/// text with its status as the value, so the icon is never the only sign.
struct ReviewCriteriaSection: View {
    @Environment(\.locale) private var locale

    let criteria: [ReviewCriterionLine]
    let count: ReviewCriteriaCount?

    var body: some View {
        CardSection(title: .taskCriteria, identifier: "review-workspace-criteria") {
            if let count {
                Text(verbatim: count.reading(in: locale))
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review-workspace-criteria-count")
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(criteria.enumerated()), id: \.offset) { place, line in
                    ReviewCriterionRow(line: line)
                    if place < criteria.count - 1 {
                        Divider().overlay(ColorToken.line.color)
                    }
                }
            }
        }
    }
}
