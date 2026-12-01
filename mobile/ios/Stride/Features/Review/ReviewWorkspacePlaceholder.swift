import SwiftUI

/// The iPad workspace's detail before a review is picked in the queue beside
/// it. An empty queue shows the shared `EmptyStateView` instead.
struct ReviewWorkspacePlaceholder: View {
    let message: LocalizedStringResource
    let identifier: String

    var body: some View {
        Text(message)
            .textStyle(.body)
            .foregroundStyle(ColorToken.ink2.color)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ColorToken.bg.color)
            .accessibilityIdentifier(identifier)
    }
}
