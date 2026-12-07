import SwiftUI

/// A goal's card in a board's column (W3033): the goal's identifier, its done
/// of total and its title in the design's violet, smaller than a task card,
/// above the goal's tasks. The card itself is not a control: VoiceOver reads
/// it as one element naming the goal and its progress. On a Backlog the
/// person may change it has a check beside it that picks the goal, which
/// moves all of its Backlog tasks to Ready (W3034), as a task card's check
/// does. The goal's title is server text, shown as plain text.
struct BoardGoalCard: View {
    @Environment(\.locale) private var locale

    let goal: BoardGoalContent
    /// nil where goals cannot be picked.
    var pick: BoardPick?

    var body: some View {
        let shape: RoundedRectangle = .rect(cornerRadius: DesignTokens.Radius.md)

        HStack(alignment: .top, spacing: 0) {
            if let pick {
                BoardPickCheck(
                    pick: pick,
                    label: .boardsPromoteSelect(identifier: goal.identifier),
                    identifier: "board-goal-pick"
                )
            }

            VStack(alignment: .leading, spacing: 4) {
                BoardGoalCardTopRow(identifier: goal.identifier, fraction: goal.fraction(in: locale))
                HyphenatingText(text: goal.title, style: .footnote, weight: .semibold)
                    .foregroundStyle(ColorToken.strideVioletInk.color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(Text(verbatim: goal.reading(in: locale)))
            .accessibilityIdentifier("board-goal-card")
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 10))
        .background {
            shape.fill(ColorToken.strideVioletSoft.color)
        }
        .overlay {
            shape.strokeBorder(ColorToken.strideViolet.color, lineWidth: 1)
        }
        .overlay {
            // A picked goal's edge, as a picked task card's: stride-orange-ink,
            // which reaches 3:1 in both themes, over the violet one.
            if pick?.isSelected == true {
                shape.strokeBorder(ColorToken.strideOrangeInk.color, lineWidth: 2)
            }
        }
    }
}

#if DEBUG
#Preview("Goal card") {
    BoardGoalCard(goal: BoardGoalContent(
        id: 4790, identifier: "G88", title: "Ship the Stride app", done: 2, total: 7
    ))
    .padding()
}

#Preview("Goal card, picked") {
    BoardGoalCard(
        goal: BoardGoalContent(id: 4790, identifier: "G88", title: "Ship the Stride app", done: 2, total: 7),
        pick: BoardPick(isSelected: true, isEnabled: true, hint: .boardsPromoteGoalHint) {}
    )
    .padding()
}
#endif
