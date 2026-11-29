import SwiftUI

/// The tab's title, with the Live marker while the roster is the server's
/// latest.
struct AgentsHeader: View {
    let isLive: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(.tabAgents)
                .textStyle(.largeTitle)
                .foregroundStyle(ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tab-title")
            if isLive {
                LiveMarker()
            }
            Spacer(minLength: 0)
        }
    }
}

/// A dot in the done colour and "Live", read as one.
private struct LiveMarker: View {
    @ScaledMetric(relativeTo: .footnote) private var dot: CGFloat = 7

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(ColorToken.stDone.color)
                .frame(width: dot, height: dot)
                .accessibilityHidden(true)
            Text(.agentsLive)
                .textStyle(.footnote)
                .fontWeight(.medium)
                .foregroundStyle(ColorToken.ink2.color)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("agents-live")
    }
}
