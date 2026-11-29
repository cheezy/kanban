import SwiftUI

/// One goal on the Goals list: its identifier and title with a Hook failed or
/// Done pill, or its done fraction; its progress bar; then what waits on the
/// person and what is in progress, beside its board and its target or
/// "No target".
struct GoalsRowView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let row: GoalsRow

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            GoalRowTitle(row: row.goal)
            ProgressBar(counts: row.goal.card.progress)
            meta
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The note and the place on one line, or one over the other at the
    /// accessibility sizes.
    private var meta: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        return layout {
            if let note = row.goal.note(in: locale) {
                Text(verbatim: note)
                    .foregroundStyle(ColorToken.ink3.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
            } else if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Text(row.place(in: locale))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("goals-row-place")
        }
        .textStyle(.footnote)
    }
}
