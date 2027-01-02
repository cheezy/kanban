import SwiftUI

/// One row of Working now: the agent's avatar, its name with its pill at the
/// right, and under both each task it holds with its step, or what its
/// session between tasks runs, and when it was last active. At the
/// accessibility sizes each takes a line of its own, the pill under the name.
/// A tap on a task's line opens the task. VoiceOver reads the row as one
/// sentence: a double tap opens its first task, and its actions name each.
struct AgentRowView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let row: AgentRow
    /// The time the steps and the last activity are counted to.
    let now: Date
    let open: (AppRoute) -> Void

    var body: some View {
        // One element whether or not it opens a task, so VoiceOver stays on a
        // row whose agent claims its first one.
        content
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: row.spoken(in: locale, now: now)))
            .accessibilityInputLabels(row.inputNames.map { Text(verbatim: $0) })
            .accessibilityIdentifier("agent-row")
            .accessibilityAddTraits(row.opensATask ? .isButton : [])
            .accessibilityRespondsToUserInteraction(row.opensATask)
            .accessibilityAction { row.route.map(open) }
            .accessibilityActions {
                ForEach(Array(row.opening.enumerated()), id: \.offset) { _, line in
                    Button(.agentOpenTask(identifier: line.identifier)) {
                        line.route.map(open)
                    }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    avatar
                    name
                }
                pill
                details
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                avatar
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 8) {
                        name
                        // The name wraps before the pill's word does.
                        pill.layoutPriority(1)
                    }
                    details
                }
            }
        }
    }

    private var avatar: some View {
        AgentAvatar(row.avatar)
    }

    private var name: some View {
        Text(verbatim: row.avatar.name)
            .textStyle(.callout)
            .fontWeight(.semibold)
            .foregroundStyle(ColorToken.ink.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var pill: some View {
        StatusPill(row.chip.label, tone: row.chip.tone, shape: row.chip.shape, hyphenates: true)
    }

    @ViewBuilder
    private var details: some View {
        if !row.lines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(row.lines.enumerated()), id: \.offset) { _, line in
                    AgentTaskLineView(line: line, now: now, open: open)
                }
            }
        }
        if let running = row.running {
            AgentStepChipView(chip: running, now: now)
        }
        if let note = row.note(in: locale) {
            Text(verbatim: note)
                .textStyle(.footnote)
                .foregroundStyle(ColorToken.ink2.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        Text(verbatim: row.activity(in: locale, now: now))
            .textStyle(.footnote)
            .foregroundStyle(ColorToken.ink3.color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
