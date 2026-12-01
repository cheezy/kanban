import SwiftUI

/// The iPad workspace's spec (design TabletReview): what the agent says it
/// did, each acceptance criterion, the verdicts, tests and checks, and the
/// files, flagged first. A file picked here shows beside the spec, and the
/// one shown is marked. The server's text is shown as plain text.
struct SpecPane: View {
    let content: ReviewContent
    /// The index of the file shown beside the spec.
    let shownFileIndex: Int?
    /// Whether to say that Approve still asks for Face ID or Touch ID.
    let showsApprovalNote: Bool
    /// Whether the verdict tiles go one to a row, as in a narrow column.
    var tilesInOneColumn = false
    let select: (ReviewFileTarget) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(content.specSections, id: \.self) { section in
                ReviewSectionView(
                    section: section,
                    content: content,
                    tilesInOneColumn: tilesInOneColumn,
                    shownFileIndex: shownFileIndex,
                    select: select
                )
            }
            if showsApprovalNote {
                Text(.reviewApproveBiometric)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink2.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityRespondsToUserInteraction(false)
                    .accessibilityIdentifier("review-workspace-approval-note")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review-workspace-spec")
    }
}
