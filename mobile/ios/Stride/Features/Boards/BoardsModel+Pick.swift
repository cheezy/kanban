import Foundation

/// How each Backlog row's check reads and acts (design 6.9, W3034), so the
/// view only draws what the model hands it.
extension BoardsModel {
    /// How the row's card or goal is picked, on a Backlog whose cards can
    /// be; nil where nothing can be picked. A card under a picked goal shows
    /// picked and cannot change: it moves with its goal.
    func pick(for row: BoardColumnSections.Row) -> BoardPick? {
        guard canPick else { return nil }

        switch row {
        case .goal(let goal):
            return BoardPick(
                isSelected: promotion.isGoalSelected(goal.id),
                isEnabled: canToggle(goal),
                hint: goalPickHint
            ) { [self] in
                toggle(goal)
            }
        case .task(let card, _):
            return BoardPick(
                isSelected: promotion.isPicked(card.id, goal: card.parentID),
                isEnabled: canToggle(card),
                hint: pickHint(for: card)
            ) { [self] in
                toggle(card)
            }
        }
    }

    /// Picks the card or puts it back, when its check can change.
    func toggle(_ card: BoardCardContent) {
        guard canToggle(card) else { return }

        promotion.toggle(card.id, goal: card.parentID)
    }

    /// What VoiceOver adds after a card's check: that it moves with its
    /// picked goal, or nothing.
    func pickHint(for card: BoardCardContent) -> LocalizedStringResource? {
        promotion.isPickedWithGoal(card.parentID) ? .boardsPromoteWithGoal : nil
    }

    /// What VoiceOver adds after a goal's check: what picking it moves.
    var goalPickHint: LocalizedStringResource {
        .boardsPromoteGoalHint
    }
}
