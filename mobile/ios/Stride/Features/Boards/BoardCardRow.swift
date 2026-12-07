import SwiftUI

/// One card of a board's column on its `.tcard` chrome: the card, which opens
/// the read-only task, and, on a Backlog the person may change, a check that
/// picks it to move to Ready (design 6.9). The check is a button of its own,
/// so tapping the card still opens the task and VoiceOver reads the two
/// apart.
struct BoardCardRow: View {
    let card: BoardCardContent
    let target: TaskTarget
    /// nil where cards cannot be picked.
    let pick: BoardPick?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CardChrome.Kind.task.radius)

        HStack(alignment: .top, spacing: 0) {
            if let pick {
                BoardPickCheck(
                    pick: pick,
                    label: .boardsPromoteSelect(identifier: card.identifier),
                    identifier: "board-card-pick"
                )
            }

            NavigationLink(value: AppRoute.task(target)) {
                BoardCardView(card: card)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // One button that reads the card's parts in turn.
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("board-card")
        }
        .cardChrome(.task)
        .overlay {
            if pick?.isSelected == true {
                // stride-orange-ink, not the design's stride-orange, so the
                // edge reaches 3:1 on the card in both themes.
                shape.strokeBorder(ColorToken.strideOrangeInk.color, lineWidth: 2)
            }
        }
    }
}
