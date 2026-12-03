import SwiftUI

/// One file: flagged or not, its path and its added and removed lines.
struct ReviewFileRowView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    let file: ReviewFileRow
    /// The file the iPad workspace shows beside the spec, marked with an
    /// orange bar at its leading edge, as the queue marks its selected row;
    /// a bar, not a fill, keeps every ink on the card's own surface.
    var isSelected = false
    /// Whether the path takes a line of its own whatever the text size, as
    /// in the iPad workspace's narrow spec column.
    var stacks = false

    /// At the accessibility sizes, or in a narrow column, the path takes the
    /// full width, with the flag above it and the counts below; beside them
    /// it broke every few characters, and in the iPhone Duo's narrow spec
    /// column the flag and the counts broke too ("flagge d", D490).
    nonisolated static func pathOnItsOwnLine(narrowColumn: Bool, isAccessibilitySize: Bool) -> Bool {
        narrowColumn || isAccessibilitySize
    }

    var body: some View {
        let stacked = Self.pathOnItsOwnLine(narrowColumn: stacks, isAccessibilitySize: typeSize.isAccessibilitySize)
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            // Beside the path the flag and the counts keep their width;
            // on lines of their own they have the row's and may wrap.
            flag
                .fixedSize(horizontal: !stacked, vertical: false)
            path
            HStack(spacing: 8) { counts }
                .fixedSize(horizontal: !stacked, vertical: false)
        }
        .padding(.vertical, stacked ? 8 : 0)
        .frame(minHeight: 44)
        .padding(.leading, SelectionBar.contentInset(isSelected: isSelected))
        .overlay(alignment: .leading) {
            if isSelected {
                SelectionBar()
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: file.reading(in: locale)))
        .accessibilityIdentifier(file.isFlagged ? "review-file-flagged" : "review-file")
    }

    @ViewBuilder private var flag: some View {
        if file.isFlagged {
            StatusPill(.reviewFlagged, tone: .blocked)
        }
    }

    private var path: some View {
        Text(verbatim: file.path)
            .textStyle(.code)
            .foregroundStyle(ColorToken.ink.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var counts: some View {
        if let additions = file.additions {
            Text(verbatim: LineCountText.added(additions, in: locale))
                .textStyle(.code)
                .foregroundStyle(ColorToken.stDone.color)
        }
        if let deletions = file.deletions {
            Text(verbatim: LineCountText.removed(deletions, in: locale))
                .textStyle(.code)
                .foregroundStyle(ColorToken.stBlocked.color)
        }
        if file.opens {
            Image(systemName: "chevron.right")
                .foregroundStyle(ColorToken.ink3.color)
                .accessibilityHidden(true)
        }
    }
}
