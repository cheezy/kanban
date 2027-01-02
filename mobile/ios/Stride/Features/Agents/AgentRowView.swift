import SwiftUI

/// One agent of Working now: its avatar, its name with its pill at the right,
/// and under both what it works on, whether its plugin reports nothing while
/// it works, and when it was last active. At the accessibility sizes each
/// takes a line of its own, the pill under the name. VoiceOver reads it as
/// one element.
struct AgentRowView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let row: AgentRow
    /// The time the last activity is counted back from.
    let now: Date

    var body: some View {
        Group {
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
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("agent-row")
    }

    private var avatar: some View {
        AgentAvatar(row.avatar)
            .accessibilityHidden(true)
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
            .accessibilityIdentifier("agent-chip")
    }

    @ViewBuilder
    private var details: some View {
        if let summary = row.summary(in: locale) {
            Text(verbatim: summary)
                .textStyle(.footnote)
                .foregroundStyle(ColorToken.ink2.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        if row.saysNoLiveReporting {
            noLiveReporting
        }
        Text(verbatim: row.activity(in: locale, now: now))
            .textStyle(.footnote)
            .foregroundStyle(ColorToken.ink3.color)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The design's outlined `chip`, grey, since it is a fact and not a state.
    private var noLiveReporting: some View {
        Text(.agentNoLiveReporting)
            .textStyle(.footnote)
            .fontWeight(.medium)
            .foregroundStyle(ColorToken.ink2.color)
            .fixedSize(horizontal: false, vertical: true)
            .pillChrome(outline: ColorToken.line.color, isRoomy: true)
            .accessibilityIdentifier("agent-no-live-reporting")
    }
}
