import SwiftUI

/// One section of a review, as the phone's review screen and the iPad
/// workspace's spec both show it. Given `select`, a file opens beside the
/// spec, where the one shown is marked, in place of pushing its screen.
struct ReviewSectionView: View {
    let section: ReviewSectionKind
    let content: ReviewContent
    /// Whether the verdict tiles go one to a row, as in a narrow column.
    var tilesInOneColumn = false
    /// The index of the file shown beside the spec.
    var shownFileIndex: Int?
    var select: ((ReviewFileTarget) -> Void)?

    var body: some View {
        switch section {
        case .summary:
            CardSection(title: .reviewSummary, identifier: "review-summary") {
                Text(verbatim: content.summary ?? "")
                    .textStyle(.body)
                    .foregroundStyle(ColorToken.ink2.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .criteria:
            ReviewCriteriaSection(criteria: content.criteria, count: content.criteriaCount)
        case .verdicts:
            ReviewVerdictsSection(content: content, inOneColumn: tilesInOneColumn)
        case .checks:
            ReviewChecksSection(content: content)
        case .files:
            // A column too narrow for two tiles is too narrow for a flag, a
            // path and its counts on one line too (D490).
            ReviewFilesSection(content: content, selectedIndex: shownFileIndex, stacksRows: tilesInOneColumn, select: select)
        }
    }
}
