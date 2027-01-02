import SwiftUI

/// One task of an agent's row: the identifier and the title, or one over the
/// other at the accessibility sizes, and under them the chips. The whole
/// line, at least 44 points high, opens the task when the server said which
/// one it is.
struct AgentTaskLineView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let line: AgentTaskLine
    /// The time each step is counted to.
    let now: Date
    let open: (AppRoute) -> Void

    var body: some View {
        if let route = line.route {
            Button {
                open(route)
            } label: {
                content
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            task
            FlowLayout(spacing: 6) {
                ForEach(Array(line.chips.enumerated()), id: \.offset) { _, chip in
                    AgentStepChipView(chip: chip, now: now)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }

    private var task: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))

        return layout {
            Text(verbatim: line.identifier)
                .textStyle(.code)
                .foregroundStyle(ColorToken.ink3.color)
                .fixedSize()
            HyphenatingText(text: line.title, style: .footnote)
                .foregroundStyle(ColorToken.ink2.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
