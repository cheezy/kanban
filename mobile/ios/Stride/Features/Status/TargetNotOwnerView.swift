import SwiftUI

/// A target the server will not show the person (a 404): only its owner can
/// open it, or it is gone. It shows none of the target's detail and offers
/// the Goals list instead.
struct TargetNotOwnerView: View {
    let showGoals: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock")
                .textStyle(.largeTitle)
                .foregroundStyle(ColorToken.ink3.color)
                .accessibilityHidden(true)
            Text(.targetsOwnerOnly)
                .textStyle(.body)
                .foregroundStyle(ColorToken.ink2.color)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("target-not-owner")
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
