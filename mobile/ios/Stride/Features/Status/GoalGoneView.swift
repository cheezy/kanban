import SwiftUI

/// A goal the server no longer shows the person (a 404): it was archived or
/// deleted, or its board is no longer theirs. It shows none of the goal's
/// detail and offers the Goals list instead.
struct GoalGoneView: View {
    let showGoals: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "archivebox")
                .textStyle(.largeTitle)
                .foregroundStyle(ColorToken.ink3.color)
                .accessibilityHidden(true)
            Text(.goalGone)
                .textStyle(.body)
                .foregroundStyle(ColorToken.ink2.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("goal-gone")
            Button(action: showGoals) {
                Text(.targetShowGoals)
            }
            .buttonStyle(.stride)
            .accessibilityIdentifier("goal-show-goals")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .accessibilityElement(children: .contain)
    }
}
