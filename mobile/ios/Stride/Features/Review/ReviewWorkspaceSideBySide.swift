import SwiftUI

/// The iPad workspace lying down (design TabletReview): the header and its
/// buttons across the top, then the spec and the file side by side, each
/// scrolling on its own.
struct ReviewWorkspaceSideBySide<Header: View, Spec: View, Diff: View>: View {
    /// The spec column's width.
    let specWidth: Double
    let refresh: () async -> Void
    @ViewBuilder let header: Header
    @ViewBuilder let spec: Spec
    @ViewBuilder let diff: Diff

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                header
            }
            .padding(.horizontal, ReviewWorkspaceLayout.padding)
            .padding(.vertical, 16)
            Divider().overlay(ColorToken.line.color)
            HStack(alignment: .top, spacing: ReviewWorkspaceLayout.gap) {
                ScrollView {
                    spec
                        .padding(.vertical, ReviewWorkspaceLayout.padding)
                }
                .frame(width: specWidth)
                .refreshable { await refresh() }
                ScrollView {
                    diff
                        .padding(.vertical, ReviewWorkspaceLayout.padding)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, ReviewWorkspaceLayout.padding)
        }
    }
}
