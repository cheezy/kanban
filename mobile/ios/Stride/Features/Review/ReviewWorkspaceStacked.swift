import SwiftUI

/// The iPad workspace in one column, as upright, in a narrow window and at
/// the accessibility text sizes: everything scrolls together, kept to a
/// readable width.
struct ReviewWorkspaceStacked<Content: View>: View {
    let refresh: () async -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await refresh() }
    }
}
