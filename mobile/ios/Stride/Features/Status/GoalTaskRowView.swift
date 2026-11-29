import SwiftUI

/// One task on the Goal screen: its identifier with how long it has been in
/// its column, its title, and the agent on it when there is one.
struct GoalTaskRowView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let row: GoalTaskRow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            topLine
            Text(verbatim: row.title)
                .textStyle(.subheadline)
                .fontWeight(.medium)
                .foregroundStyle(ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let agent = row.agent {
                DecisionAgentRow(agent: agent)
                    .accessibilityIdentifier("goal-task-agent")
            }
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    /// The identifier and the time on one line, or one over the other at the
    /// accessibility sizes.
    private var topLine: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))

        return layout {
            Text(verbatim: row.identifier)
                .textStyle(.code)
                .foregroundStyle(ColorToken.ink3.color)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
            GoalTaskAge(row: row)
        }
    }
}
