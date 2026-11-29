import SwiftUI

/// One card of a board's column on its `.tcard` chrome: the card, which opens
/// the read-only task, and, on a Backlog the person may change, a check that
/// picks it to move to Ready (design 6.9). The check is a button of its own,
/// so tapping the card still opens the task and VoiceOver reads the two
/// apart.
struct BoardCardRow: View {
    /// Picking the card: whether it is picked, whether it can be changed now
    /// and what a tap does.
    struct Pick {
        let isSelected: Bool
        let isEnabled: Bool
        let toggle: () -> Void
    }

    /// The check's circle and tick, which grow with the text.
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 24
    @ScaledMetric(relativeTo: .body) private var tick: CGFloat = 12

    let card: BoardCardContent
    let target: TaskTarget
    /// nil where cards cannot be picked.
    let pick: Pick?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CardChrome.Kind.task.radius)

        HStack(alignment: .top, spacing: 0) {
            if let pick {
                check(pick)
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

    /// The design's `.check`: a 24-point circle at the default size, filled
    /// with a tick when picked, inside a target at least 44 points across
    /// that reaches into the card's padding so the circle sits where the
    /// design draws it.
    private func check(_ pick: Pick) -> some View {
        Button(action: pick.toggle) {
            ZStack {
                if pick.isSelected {
                    Circle().fill(ColorToken.strideOrangeInk.color)
                    Image(systemName: "checkmark")
                        .resizable()
                        .scaledToFit()
                        .fontWeight(.bold)
                        .frame(width: tick, height: tick)
                        .foregroundStyle(ColorToken.surface.color)
                } else {
                    Circle().strokeBorder(Color(.lineInput), lineWidth: 1.5)
                }
            }
            .frame(width: circle, height: circle)
            .frame(width: max(44, circle + 20), height: max(44, circle + 20))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!pick.isEnabled)
        .padding(.leading, -10)
        .padding(.top, -10)
        .accessibilityLabel(Text(.boardsPromoteSelect(identifier: card.identifier)))
        .accessibilityAddTraits(pick.isSelected ? .isSelected : [])
        .accessibilityIdentifier("board-card-pick")
    }
}
