import SwiftUI

/// One agent of Working now: its avatar, its name, what it works on and when
/// it was last active, with its status pill, which stacks under the text at
/// the accessibility sizes. VoiceOver reads it as one element.
struct AgentRowView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let row: AgentRow
    /// The time the last activity is counted back from.
    let now: Date

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))

        layout {
            HStack(alignment: .top, spacing: 10) {
                AgentAvatar(row.avatar)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: row.avatar.name)
                        .textStyle(.callout)
                        .fontWeight(.medium)
                        .foregroundStyle(ColorToken.ink.color)
                    if let summary = row.summary(in: locale) {
                        Text(verbatim: summary)
                            .textStyle(.footnote)
                            .foregroundStyle(ColorToken.ink2.color)
                    }
                    Text(verbatim: row.activity(in: locale, now: now))
                        .textStyle(.footnote)
                        .foregroundStyle(ColorToken.ink3.color)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            StatusPill(row.chip.label, tone: row.chip.tone)
                .accessibilityIdentifier("agent-chip")
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("agent-row")
    }
}
