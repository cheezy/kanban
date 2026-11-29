import SwiftUI

/// "Why it's at risk": the server's reasons for an at-risk target, as the
/// web's explainer gives them. The slipped estimate in the web's sentence,
/// then each stalled goal with its agents and why each is stalled. It is a
/// notice, on `st-doing-soft` with only its icon in `st-doing`.
struct TargetRiskBox: View {
    @Environment(\.locale) private var locale

    let risk: TargetRisk

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(ColorToken.stDoing.color)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                Text(.targetRiskHeading)
                    .fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let slip = risk.slip(in: locale) {
                    Text(slip)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("target-risk-slip")
                }
                ForEach(risk.stalled) { goal in
                    stalled(goal)
                }
            }
            .textStyle(.subheadline)
            .foregroundStyle(ColorToken.ink.color)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(ColorToken.stDoingSoft.color, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("target-risk")
    }

    /// One stalled goal, then each agent's name with a pill per reason.
    private func stalled(_ goal: TargetStalledGoal) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: goal.heading)
                .fontWeight(.medium)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(goal.agents.enumerated()), id: \.offset) { _, agent in
                FlowLayout(spacing: 6) {
                    Text(verbatim: agent.name)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(agent.reasons.enumerated()), id: \.offset) { _, reason in
                        StatusPill(reason.label, tone: reason.tone)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("target-risk-stalled")
    }
}
