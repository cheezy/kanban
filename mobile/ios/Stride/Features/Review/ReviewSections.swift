import SwiftUI

/// The review's sections, in order.
struct ReviewSections: View {
    let content: ReviewContent
    let conflict: ReviewConflictState?
    /// The change's size when this device may not approve it, for the notice.
    let largeChange: ReviewChangeSize?
    let reload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ReviewHeader(content: content)
            if let conflict {
                ReviewConflictNotice(conflict: conflict, reload: reload)
            }
            if let largeChange {
                ReviewLargeNotice(size: largeChange)
            }
            ForEach(content.sections, id: \.self) { section in
                ReviewSectionView(section: section, content: content)
            }
        }
    }
}
