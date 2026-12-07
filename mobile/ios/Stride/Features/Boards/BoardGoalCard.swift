import SwiftUI

/// A goal's card in a board's column (W3033): the goal's identifier, its done
/// of total and its title in the design's violet, smaller than a task card,
/// above the goal's tasks. It is not a control: VoiceOver reads it as one
/// element naming the goal and its progress. The goal's title is server text,
/// shown as plain text.
struct BoardGoalCard: View {
    @Environment(\.locale) private var locale

    let goal: BoardGoalContent

    var body: some View {
        let shape: RoundedRectangle = .rect(cornerRadius: DesignTokens.Radius.md)

        VStack(alignment: .leading, spacing: 4) {
            BoardGoalCardTopRow(identifier: goal.identifier, fraction: goal.fraction(in: locale))
            HyphenatingText(text: goal.title, style: .footnote, weight: .semibold)
                .foregroundStyle(ColorToken.strideVioletInk.color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 10))
        .background {
            shape.fill(ColorToken.strideVioletSoft.color)
        }
        .overlay {
            shape.strokeBorder(ColorToken.strideViolet.color, lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(Text(verbatim: goal.reading(in: locale)))
        .accessibilityIdentifier("board-goal-card")
    }
}

#if DEBUG
#Preview("Goal card") {
    BoardGoalCard(goal: BoardGoalContent(
        id: 4790, identifier: "G88", title: "Ship the Stride app", done: 2, total: 7
    ))
    .padding()
}
#endif
