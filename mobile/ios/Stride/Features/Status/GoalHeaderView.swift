import SwiftUI

/// The Goal screen's header: the identifier and board, the title, the
/// agents who worked on the goal beside its done fraction, its progress bar,
/// and the target it is part of.
struct GoalHeaderView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let content: GoalDetailContent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: content.identifierLine)
                .textStyle(.code)
                .foregroundStyle(ColorToken.ink3.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("goal-identifier")
            Text(verbatim: content.header.card.title)
                .textStyle(.title)
                .foregroundStyle(ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("goal-title")
            agents
            // VoiceOver reads the counts from the bar, an 8-point element that
            // is not a control, so the audit holds it to no tap target's size.
            ProgressBar(counts: content.header.card.progress)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier("goal-progress")
            if let partOf = content.partOf {
                Text(partOf)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("goal-part-of")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// The avatars and names beside the fraction, or over it at the
    /// accessibility sizes.
    private var agents: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))

        return layout {
            if let names = content.agentNames(in: locale) {
                HStack(spacing: 4) {
                    ForEach(Array(content.avatars.enumerated()), id: \.offset) { _, avatar in
                        AgentAvatar(avatar, size: .small)
                            .accessibilityHidden(true)
                    }
                }
                Text(verbatim: names)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
                    .accessibilityIdentifier("goal-agents")
            } else if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            // The bar reads the counts in full, so VoiceOver skips the fraction.
            Text(verbatim: content.header.fraction(in: locale))
                .textStyle(.code)
                .fontWeight(.semibold)
                .foregroundStyle(ColorToken.ink2.color)
                .accessibilityHidden(true)
        }
    }
}
