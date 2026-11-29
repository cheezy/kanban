import SwiftUI

/// One card of a board's column (design 6.9): its identifier, priority dot
/// and first label, its title, and its criteria, key files and security
/// notes counted. The server's text is shown as plain text. `BoardCardRow`
/// puts it on its card.
struct BoardCardView: View {
    let card: BoardCardContent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                IdentifierWithPriority(identifier: card.identifier, priority: card.priority)
                Spacer(minLength: 8)
                if let label = card.label {
                    BoardLabelChip(label: label)
                }
            }

            // The design's title is 15 points at weight 500.
            Text(verbatim: card.title)
                .textStyle(.body)
                .fontWeight(.medium)
                .foregroundStyle(ColorToken.ink.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("board-card-title")

            FlowLayout(spacing: 10) {
                ForEach(Array(card.counts.enumerated()), id: \.offset) { _, count in
                    Text(count)
                        .textStyle(.footnote)
                        .foregroundStyle(ColorToken.ink3.color)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("board-card-counts")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
