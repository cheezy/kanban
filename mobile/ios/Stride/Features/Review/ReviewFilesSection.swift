import SwiftUI

/// "Files · N", flagged first. A file with a stored diff opens it: on its
/// own screen, or, given `select`, beside the spec in the iPad workspace,
/// where the file shown is marked selected.
struct ReviewFilesSection: View {
    let content: ReviewContent
    /// The index of the file the workspace shows.
    var selectedIndex: Int?
    /// Whether each row puts its path on a line of its own, as in a narrow
    /// column.
    var stacksRows = false
    /// Shows a file beside the spec, in place of pushing its screen.
    var select: ((ReviewFileTarget) -> Void)?

    var body: some View {
        CardSection(title: .reviewFiles(count: content.files.count), identifier: "review-files") {
            if content.hasFlaggedFiles {
                Text(.reviewFlaggedFirst)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink2.color)
                    .accessibilityIdentifier("review-flagged-first")
            }
        } content: {
            // Eager: one task's files, and a lazy stack lets go of rows the
            // Dynamic Type audit pushes off the screen.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(content.files) { file in
                    row(file, target: content.fileTarget(for: file))
                    if file.id != content.files.last?.id {
                        Divider().overlay(ColorToken.line.color)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("review-file-rows")
        }
    }

    /// A file's row: a button beside the spec, a link to its own screen, or
    /// plain text for a file with no stored diff.
    @ViewBuilder
    private func row(_ file: ReviewFileRow, target: ReviewFileTarget?) -> some View {
        if let target, let select {
            let isShown = file.isShown(at: selectedIndex)
            Button { select(target) } label: {
                ReviewFileRowView(file: file, isSelected: isShown, stacks: stacksRows)
            }
            .buttonStyle(.plain)
            .accessibilitySelected(isShown)
        } else if let target {
            NavigationLink(value: AppRoute.reviewFile(target)) {
                ReviewFileRowView(file: file, stacks: stacksRows)
            }
            .buttonStyle(.plain)
        } else {
            ReviewFileRowView(file: file, stacks: stacksRows)
        }
    }
}
