import SwiftUI

/// The iPad's status detail column before a target or goal is picked in the
/// list beside it.
struct StatusDetailPlaceholder: View {
    var body: some View {
        Text(.agentsDetailEmpty)
            .textStyle(.body)
            .foregroundStyle(ColorToken.ink2.color)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ColorToken.bg.color)
            .accessibilityIdentifier("status-detail-empty")
    }
}
