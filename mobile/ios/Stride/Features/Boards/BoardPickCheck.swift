import SwiftUI

/// The design's `.check` on a Backlog card or goal (design 6.9): a 24-point
/// circle at the default size, filled with a tick when picked, inside a
/// target at least 44 points across that reaches into the card's padding so
/// the circle sits where the design draws it. It is a button of its own, so
/// tapping the card beside it still does what the card does.
struct BoardPickCheck: View {
    /// The circle and tick, which grow with the text.
    @ScaledMetric(relativeTo: .body) private var circle: Double = 24
    @ScaledMetric(relativeTo: .body) private var tick: Double = 12

    let pick: BoardPick
    /// VoiceOver's name for the check: "Select W2714".
    let label: LocalizedStringResource
    let identifier: String

    var body: some View {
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
                    Circle().strokeBorder(pick.ring, lineWidth: 1.5)
                }
            }
            .frame(width: circle, height: circle)
            .frame(width: max(44, circle + 20), height: max(44, circle + 20))
            .contentShape(.rect)
        }
        .buttonStyle(BoardPickCheckStyle())
        .disabled(!pick.isEnabled)
        .padding(.leading, -10)
        .padding(.top, -10)
        .accessibilityLabel(Text(label))
        .accessibilityHint(pick.hintText)
        .accessibilityAddTraits(pick.traits)
        .accessibilityIdentifier(identifier)
    }
}
