import SwiftUI

/// The chosen board: its initials, its name, "1 agent idle · Ready is
/// empty" and, for a board the person can only read, a Read-only pill. The
/// whole header opens the board picker, which groups every board the server
/// lists by workspace, then Personal, then shared (design 5.1).
struct BoardsHeader: View {
    @Environment(\.locale) private var locale

    @ScaledMetric(relativeTo: .title) private var badgeSide = 32

    let header: BoardHeaderContent
    let groups: [BoardGroup]
    let choose: (Int) -> Void

    var body: some View {
        Menu {
            ForEach(groups) { group in
                Section(group.heading(in: locale)) {
                    ForEach(group.boards) { board in
                        Button {
                            choose(board.id)
                        } label: {
                            if board.id == header.boardID {
                                Label { Text(verbatim: board.name) } icon: { Image(systemName: "checkmark") }
                            } else {
                                Text(verbatim: board.name)
                            }
                        }
                        // The design's rows are radio items: the chosen
                        // board is heard as selected, not only seen ticked.
                        .accessibilityAddTraits(board.id == header.boardID ? .isSelected : [])
                    }
                }
            }
        } label: {
            label
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: header.name))
        // The status and, on a board the person can only read, Read-only:
        // the label and value replace what the pill would say.
        .accessibilityValue(Text(verbatim: header.reading(in: locale)))
        .accessibilityHint(Text(.boardsChoose))
        .accessibilityIdentifier("board-picker")
    }

    private var label: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(verbatim: header.initials)
                .textStyle(.code)
                .fontWeight(.bold)
                .foregroundStyle(ColorToken.stDone.color)
                .frame(minWidth: badgeSide, minHeight: badgeSide)
                .background(ColorToken.stDoneSoft.color, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
                // The UI tests' audit filter finds the badge by this.
                .accessibilityIdentifier("board-initials")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(verbatim: header.name)
                        .textStyle(.title)
                        .foregroundStyle(ColorToken.ink.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("board-name")
                    if header.isReadOnly {
                        StatusPill(.boardsReadOnly, tone: .backlog)
                            .accessibilityIdentifier("board-read-only")
                    }
                }
                Text(verbatim: header.status(in: locale))
                    .textStyle(.subheadline)
                    .foregroundStyle(ColorToken.ink3.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("board-status")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.up.chevron.down")
                .foregroundStyle(ColorToken.ink3.color)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
