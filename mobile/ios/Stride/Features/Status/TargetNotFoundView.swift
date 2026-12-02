import SwiftUI

/// A target the server will not show the person (a 404): it is gone, or they
/// may no longer view it. It says the target cannot be opened, without
/// claiming only its owner can, shows none of the target's detail and offers
/// the Goals list instead.
struct TargetNotFoundView: View {
    let showGoals: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock")
                .textStyle(.largeTitle)
                .foregroundStyle(ColorToken.ink3.color)
                .accessibilityHidden(true)
            Text(.targetNotFound)
                .textStyle(.body)
                .foregroundStyle(ColorToken.ink2.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("target-not-found")
            Button(action: showGoals) {
                Text(.targetShowGoals)
            }
            .buttonStyle(.stride)
            .accessibilityIdentifier("target-show-goals")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .accessibilityElement(children: .contain)
    }
}
