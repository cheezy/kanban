import SwiftUI

/// The iPad review workspace's header: the offline banner, when the review
/// shows what was saved, above the review's own header.
struct ReviewWorkspaceHeader: View {
    let content: ReviewContent
    let offlineBanner: OfflineBannerContent?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let offlineBanner {
                OfflineBanner(content: offlineBanner)
                    .accessibilityIdentifier("review-offline")
            }
            ReviewHeader(content: content)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
