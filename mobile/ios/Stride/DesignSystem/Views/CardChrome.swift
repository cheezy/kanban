import SwiftUI

/// The surface, border, corners and shadow a card sits on: a decision card
/// (`.dcard`) or a board's task card (`.tcard`), which is tighter.
struct CardChrome: ViewModifier {
    enum Kind {
        /// `.dcard`: padding 14 (12 below), radius 14.
        case decision
        /// `.tcard`: padding 12, radius 10.
        case task

        var padding: EdgeInsets {
            switch self {
            case .decision: EdgeInsets(top: 14, leading: 14, bottom: 12, trailing: 14)
            case .task: EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
            }
        }

        var radius: CGFloat {
            switch self {
            case .decision: DesignTokens.Radius.xl
            case .task: DesignTokens.Radius.lg
            }
        }
    }

    let kind: Kind

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: kind.radius)

        content
            .padding(kind.padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The shadow is on the surface alone: on the whole card it would be
            // drawn under every text and button too, which blurs their edges
            // and fails the accessibility audit's contrast check (W2793).
            .background {
                shape
                    .fill(ColorToken.surface.color)
                    .shadow(color: ColorToken.ink.color.opacity(0.06), radius: 2, y: 1)
            }
            .overlay { shape.strokeBorder(ColorToken.line.color, lineWidth: 1) }
    }
}

extension View {
    /// Puts the view on a card, a decision card unless `kind` says otherwise.
    func cardChrome(_ kind: CardChrome.Kind = .decision) -> some View {
        modifier(CardChrome(kind: kind))
    }
}
