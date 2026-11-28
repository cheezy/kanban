import StrideKit
import SwiftUI

/// The Boards tab's first screen (design 6.9): the chosen board's header,
/// which opens the board picker, its column chips with their counts, Done
/// last and read-only, and the chosen column's cards. A card opens the
/// read-only task.
struct BoardsView: View {
    @Environment(\.showsDetailBar) private var showsDetailBar
    @Environment(\.locale) private var locale

    let model: BoardsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(.tabBoards)
                    .textStyle(.largeTitle)
                    .foregroundStyle(ColorToken.ink.color)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("tab-title")
                    .padding(.top, 8)

                if let banner = model.offlineBanner {
                    OfflineBanner(content: banner)
                        .accessibilityIdentifier("boards-offline")
                }

                if model.boardGone {
                    NoticeView(text: .boardsBoardGone, isProblem: true, identifier: "boards-gone") {
                        model.dismissBoardGone()
                    }
                }

                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            // A readable column on an iPad's full width.
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(ColorToken.bg.color)
        .refreshable { await model.load() }
        .toolbar(showsDetailBar ? .automatic : .hidden, for: .navigationBar)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            LoadingSkeleton(label: .boardsLoading, cardHeight: 96, identifier: "boards-loading")
        case .nothingSaved:
            NothingSavedView(message: .nowOfflineNothing, identifier: "boards-nothing-saved")
        case .empty:
            EmptyStateView(message: .boardsEmpty, identifier: "boards-empty")
        case .board:
            if let header = model.header {
                board(header)
            }
        }
    }

    private func board(_ header: BoardHeaderContent) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            BoardsHeader(header: header, groups: model.groups) { boardID in
                Task { await model.open(boardID: boardID) }
            }

            CountSegmentBar(
                items: BoardColumn.allCases,
                selection: model.column,
                // The model asks for the chosen column's cards.
                select: { column in Task { await model.choose(column) } },
                label: \.label,
                count: header.count(of:),
                identifier: "board-column",
                labelIdentifier: "board-column-label",
                // Five chips side by side fill a phone at the default size;
                // any larger, "Backlog" would shrink or clip (W2803).
                stacksFrom: .xLarge
            )

            if model.column.isReadOnly {
                Text(.boardsDoneReadOnly)
                    .textStyle(.footnote)
                    .foregroundStyle(ColorToken.ink3.color)
                    .accessibilityIdentifier("board-done-read-only")
            }

            column
        }
    }

    @ViewBuilder
    private var column: some View {
        switch model.columnState {
        case .loading:
            LoadingSkeleton(label: .boardsColumnLoading, cardHeight: 96, identifier: "board-column-loading")
        case .nothingSaved:
            NothingSavedView(message: .nowOfflineNothing, identifier: "board-column-nothing-saved")
        case .empty:
            EmptyStateView(
                message: model.column.emptyMessage(in: locale),
                identifier: "board-column-empty"
            )
        case .cards:
            cards
        }
    }

    private var cards: some View {
        LazyVStack(spacing: 10) {
            ForEach(model.cards) { card in
                if let target = model.target(for: card) {
                    NavigationLink(value: AppRoute.task(target)) {
                        BoardCardView(card: card)
                    }
                    .buttonStyle(.plain)
                    // One button that reads the card's parts in turn.
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("board-card")
                }
            }

            if model.nextPage != nil {
                Button {
                    Task { await model.loadMore() }
                } label: {
                    Text(.boardsShowMore)
                }
                .buttonStyle(.stride)
                .disabled(model.isLoadingMore)
                .accessibilityIdentifier("board-show-more")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("board-cards")
    }
}

#if DEBUG
private struct BoardsPreview: View {
    @State private var model: BoardsModel

    init(replacing replacements: [String: Data]? = nil) {
        let replacements = replacements ?? ((try? FixtureAPI.boardsAcrossWorkspaces) ?? [:])
        _model = State(initialValue: BoardsModel(api: FixtureAPI(replacing: replacements).client))
    }

    var body: some View {
        NavigationStack {
            BoardsView(model: model)
        }
        .task { await model.load() }
    }
}

#Preview("Light") {
    BoardsPreview().preferredColorScheme(.light)
}

#Preview("Dark") {
    BoardsPreview().preferredColorScheme(.dark)
}

#Preview("German, largest text") {
    BoardsPreview()
        .environment(\.locale, Locale(identifier: "de"))
        .dynamicTypeSize(.accessibility5)
}

#Preview("No boards") {
    BoardsPreview(replacing: [Operations.ListMyBoards.id: Data(#"{"data": []}"#.utf8)])
}
#endif
