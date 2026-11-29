import SwiftUI

/// The target's goals: a heading with how many are done, then one row per
/// goal, each opening its Goal status screen, or the line that says the
/// target has none yet.
struct TargetGoalsSection: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let content: TargetDetailContent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading
            if content.showsNoGoals {
                Text(.targetNoGoals)
                    .textStyle(.subheadline)
                    .foregroundStyle(ColorToken.ink2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardChrome(.task)
                    .accessibilityIdentifier("target-no-goals")
            } else {
                rows
            }
        }
    }

    private var heading: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        return layout {
            Text(.targetGoals)
                .textStyle(.label)
                .foregroundStyle(ColorToken.ink3.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("target-goals-heading")
            if !content.showsNoGoals {
                Text(content.goalsSummary)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("target-goals-summary")
            }
        }
        .padding(.top, 6)
        .padding(.horizontal, 2)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(content.goals.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider().overlay(ColorToken.line.color)
                }
                NavigationLink(value: row.route) {
                    TargetGoalRowView(row: row)
                }
                .buttonStyle(.plain)
                // One button that reads the row's parts in turn, as the
                // Targets rows do.
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("target-goal")
            }
        }
        .padding(.horizontal, 14)
        .cardChrome(.task)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("target-goals")
    }
}
