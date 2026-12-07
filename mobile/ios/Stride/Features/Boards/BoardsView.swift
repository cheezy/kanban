import StrideKit
import SwiftUI

/// The Boards tab's first screen (design 6.9): the chosen board's header,
/// which opens the board picker, its column chips with their counts, Done
/// last and read-only, and the chosen column's cards. A card opens the
/// read-only task. On a Backlog the person may change, each card has a check
/// that picks it, and the bar under the cards moves the picked ones to Ready.
struct BoardsView: View {
    @Environment(\.showsDetailBar) private var showsDetailBar
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let model: BoardsModel

    var body: some View {
        ScrollViewReader { proxy in
            page
                .onChange(of: model.promotion.notice) { _, notice in
                    guard let notice else { return }
                    show(notice, with: proxy)
                }
        }
    }

    private var page: some View {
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
        .safeAreaInset(edge: .bottom) {
            // At the accessibility sizes a pinned bar would cover most of the
            // screen, so it goes at the end of the cards instead.
            if model.showsPromoteBar, !typeSize.isAccessibilitySize {
                promoteBar(inline: false)
            }
        }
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

            if let notice = model.promotion.notice {
                NoticeView(text: notice.text(in: locale), isProblem: notice.isProblem, identifier: "board-promote-notice") {
                    model.promotion.dismissNotice()
                }
                .id(Self.noticeID)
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
        VStack(spacing: 10) {
            // Above the lazy list, not in it: the iPad's audit could not find
            // the heading there and failed it as inaccessible text (W2804).
            if model.canPick {
                Text(.boardsPromoteHeading)
                    .textStyle(.label)
                    .foregroundStyle(ColorToken.ink3.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("board-promote-heading")
            }

            cardList

            if model.showsPromoteBar, typeSize.isAccessibilitySize {
                promoteBar(inline: true)
            }
        }
    }

    private var cardList: some View {
        LazyVStack(spacing: 10) {
            ForEach(model.grouped.rows) { row in
                BoardColumnRow(
                    row: row,
                    target: row.card.flatMap(model.target(for:)),
                    pick: row.card.flatMap(pick)
                )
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

    private static let noticeID = "board-promote-notice"

    /// Brings a promote's notice, above the cards, into view, where a person
    /// who scrolled down to Move can see it, and reads it to VoiceOver.
    private func show(_ notice: PromoteNotice, with proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo(Self.noticeID, anchor: .top)
        } else {
            withAnimation { proxy.scrollTo(Self.noticeID, anchor: .top) }
        }
        AccessibilityNotification.Announcement(notice.text(in: locale).resolved(in: locale)).post()
    }

    private func promoteBar(inline: Bool) -> some View {
        @Bindable var promotion = model.promotion
        return PromoteBar(
            needsReview: $promotion.needsReview,
            count: promotion.count,
            isPromoting: promotion.isPromoting,
            canMove: model.canMove,
            isOffline: model.isOffline,
            inline: inline,
            clear: { promotion.clear() }
        ) {
            Task { await model.promote() }
        }
    }

    /// How the card is picked, on a Backlog whose cards can be.
    private func pick(_ card: BoardCardContent) -> BoardCardRow.Pick? {
        guard model.canPick else { return nil }

        let promotion = model.promotion
        return BoardCardRow.Pick(isSelected: promotion.isSelected(card.id), isEnabled: model.canToggle(card)) {
            promotion.toggle(card.id)
        }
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
