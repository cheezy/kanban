import SwiftUI

/// One column of the goal's tasks: a heading with the column's dot, name and
/// count, then a card of rows, each opening its task or its review, or the
/// line that says the column is empty. Done ends with the archived line.
struct GoalGroupSection: View {
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .caption) private var dot: CGFloat = 8

    let group: GoalTaskGroup
    /// Opens a row's task or review.
    let open: (AppRoute) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading
            if group.showsEmpty {
                Text(group.column.emptyMessage(in: locale))
                    .textStyle(.subheadline)
                    .foregroundStyle(ColorToken.ink2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardChrome(.task)
                    .accessibilityIdentifier("goal-group-empty")
            } else {
                rows
            }
            if let archived = group.archivedLine {
                Text(archived)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
                    .accessibilityIdentifier("goal-archived")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(group.identifier)
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle()
                .fill(group.tone.ink.color)
                .frame(width: dot, height: dot)
                .accessibilityHidden(true)
            Text(group.column.label)
                .textStyle(.label)
                .foregroundStyle(ColorToken.ink3.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: group.count(in: locale))
                .textStyle(.footnote)
                .foregroundStyle(ColorToken.ink3.color)
                .accessibilityIdentifier("goal-group-count")
        }
        .padding(.top, 4)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("goal-group-heading")
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider().overlay(ColorToken.line.color)
                }
                Button {
                    open(row.route)
                } label: {
                    GoalTaskRowView(row: row)
                }
                .buttonStyle(.plain)
                // One button that reads the row's parts in turn.
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("goal-task")
            }
        }
        .padding(.horizontal, 14)
        .cardChrome(.task)
    }
}
