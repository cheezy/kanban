import SwiftUI

/// A chip under an agent's name, in the design's pill: filled with its tone
/// for a state, outlined or bare for a fact. Its words wrap rather than cut
/// the time off, and a name from the server is set in the code face.
struct AgentStepChipView: View {
    @Environment(\.locale) private var locale

    let chip: AgentStepChip
    /// The time the step is counted to.
    let now: Date

    var body: some View {
        words
            .foregroundStyle(chip.tone?.ink.color ?? ColorToken.ink2.color)
            .fixedSize(horizontal: false, vertical: true)
            .pillChrome(
                fill: chip.tone?.fill.color ?? .clear,
                outline: chip.isOutlined ? ColorToken.line.color : .clear,
                isRoomy: true
            )
    }

    @ViewBuilder
    private var words: some View {
        let text = chip.text(in: locale, now: now)
        let style: StrideTextStyle = chip.isCode ? .code : .footnote

        if chip.hyphenates {
            HyphenatingText(text: text, style: style, fillsWidth: false, weight: .medium)
        } else {
            Text(verbatim: text)
                .textStyle(style)
                .fontWeight(.medium)
        }
    }
}
