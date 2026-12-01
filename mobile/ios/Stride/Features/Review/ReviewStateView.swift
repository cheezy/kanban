import SwiftUI

/// What the review screen, and the iPad review workspace, show before the
/// review does: loading, nothing saved offline, or a review that went.
struct ReviewStateView: View {
    let state: ReviewScreenState

    var body: some View {
        switch state {
        case .loading:
            LoadingSkeleton(label: .reviewLoading, cardHeight: 96, identifier: "review-loading")
        case .nothingSaved:
            NothingSavedView(message: .nowOfflineNothing, identifier: "review-nothing-saved")
        case .unavailable:
            EmptyStateView(message: .reviewUnavailable, identifier: "review-unavailable")
        case .review:
            EmptyView()
        }
    }
}
