import SwiftUI

/// One goal on the Target screen: its identifier and title with a Hook
/// failed or Done pill, or its done fraction; its progress bar; then what
/// waits on the person and what is in progress, beside the goal's board.
struct TargetGoalRowView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let row: TargetGoalRow

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            GoalRowTitle(row: row)
            ProgressBar(counts: row.card.progress)
            meta
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The note and the board on one line, or one over the other at the
    /// accessibility sizes.
    private var meta: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        return layout {
            if let note = row.note(in: locale) {
                Text(verbatim: note)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
            } else if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Text(verbatim: row.board)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("target-goal-board")
        }
        .textStyle(.footnote)
        .foregroundStyle(ColorToken.ink3.color)
    }
}
