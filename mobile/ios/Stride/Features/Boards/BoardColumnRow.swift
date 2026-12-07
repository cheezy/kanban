import SwiftUI

/// One row of a Boards column's lazy list (W3033): a goal's card, or a
/// task's card, set in when it sits under a goal, as one view per row of
/// `BoardColumnSections.rows`.
struct BoardColumnRow: View {
    let row: BoardColumnSections.Row
    /// Where the task's card opens, or nil for a goal's card and while no
    /// board is shown.
    let target: TaskTarget?
    /// How the row's card or goal is picked, or nil where it cannot be.
    let pick: BoardPick?

    /// One container per row, so the lazy list sees the same single view
    /// for every row and never runs a row's body to learn how many it has.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch row {
            case .goal(let goal):
                BoardGoalCard(goal: goal, pick: pick)
            case .task(let card, _):
                if let target {
                    BoardCardRow(card: card, target: target, pick: pick)
                        .padding(.leading, row.indent)
                }
            }
        }
    }
}
