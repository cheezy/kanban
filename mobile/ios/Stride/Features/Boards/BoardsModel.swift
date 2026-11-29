import Foundation
import Observation
import StrideKit

/// What the Boards tab shows: every board the API returns, grouped for the
/// picker by workspace, then Personal, then shared (design 5.1), and one
/// column of the chosen board at a time. The phone has no current workspace,
/// so it shows only and all the boards the server lists. Each answer is kept
/// in the cache and shown with its fetch time while offline. A column the
/// server no longer lets the person read (a 404) says the board is no longer
/// shared, forgets the board's cached columns and asks for the list again.
/// On a Backlog the person may change, cards can be picked and moved to Ready
/// (`promotion`); another board or column drops the selection.
@MainActor
@Observable
final class BoardsModel {
    typealias Boards = [Components.Schemas.MeBoard]
    typealias Page = Components.Schemas.MeColumnPage

    private(set) var groups: [BoardGroup] = []
    private(set) var selectedBoardID: Int?
    private(set) var column: BoardColumn = .backlog
    private(set) var cards: [BoardCardContent] = []
    /// The column's next page, or nil on its last.
    private(set) var nextPage: Int?
    private(set) var isLoadingMore = false
    /// The chosen board went from the person's boards while they looked.
    private(set) var boardGone = false
    private(set) var isOnline = true
    /// The last list request failed, so the list may be out of date.
    private(set) var listLoadFailed = false
    /// The last request for the shown column failed, so its cards may be out
    /// of date. Kept apart from the list's, so a column that answers again
    /// clears its own failure and never the list's.
    private(set) var columnLoadFailed = false
    private(set) var hasAnswer = false
    /// The shown column has an answer, from the server or the cache.
    private(set) var hasColumnAnswer = false
    /// The Backlog cards picked to move to Ready.
    let promotion = BoardPromotion()

    /// When the shown list and column were fetched, for the offline banner.
    private var listFetchedAt: Date?
    private var columnFetchedAt: Date?

    @ObservationIgnored private var boards: Boards = []
    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let connectivity: Connectivity
    @ObservationIgnored private let now: @Sendable () -> Date

    /// Number each request, so an answer that set out before the one shown
    /// never replaces it, whichever arrives first.
    @ObservationIgnored private var listRequests = 0
    @ObservationIgnored private var shownListRequest = 0
    @ObservationIgnored private var columnRequests = 0
    @ObservationIgnored private var shownColumnRequest = 0
    /// Bumped by `forget()`, so an answer that set out before it is dropped.
    @ObservationIgnored private var session = 0
    /// The shown column's first page, so a reload lets go only of picks it
    /// can tell left the column.
    @ObservationIgnored private var firstPageIDs: Set<Int> = []

    init(
        api: (any StrideAPI)?,
        cache: Cache? = nil,
        connectivity: Connectivity = .system,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.api = api
        self.cache = cache
        self.connectivity = connectivity
        self.now = now
    }

    // MARK: What the screen shows

    /// Offline, or the server could not be reached.
    var isOffline: Bool { !isOnline || listLoadFailed || columnLoadFailed }

    /// The oldest fetch time of what shows, while offline.
    var offlineBanner: OfflineBannerContent? {
        guard isOffline else { return nil }

        let times = [listFetchedAt, hasColumnAnswer ? columnFetchedAt : nil].compactMap { $0 }
        return times.min().map(OfflineBannerContent.init(fetchedAt:))
    }

    var state: BoardsState {
        if !boards.isEmpty, header != nil { return .board }
        if !hasAnswer { return isOffline ? .nothingSaved : .loading }
        return .empty
    }

    var columnState: BoardColumnState {
        if !cards.isEmpty { return .cards }
        if !hasColumnAnswer { return isOffline ? .nothingSaved : .loading }
        return .empty
    }

    /// The chosen board's header.
    var header: BoardHeaderContent? {
        boards.first { $0.id == selectedBoardID }.map(BoardHeaderContent.init)
    }

    /// The shown cards can be picked to move to Ready: the Backlog of a board
    /// the person may change. The server checks their access too.
    var canPick: Bool {
        column == .backlog && header.map { !$0.isReadOnly } == true
    }

    /// The promote bar shows: the cards can be picked and some are.
    var showsPromoteBar: Bool {
        canPick && promotion.count > 0
    }

    /// Move N to Ready can be tapped: a card is picked, the device is online
    /// and no promote is on its way.
    var canMove: Bool {
        showsPromoteBar && !isOffline && !promotion.isPromoting
    }

    /// The card's check can be tapped: the cards can be picked, no promote
    /// is on its way, and the card is picked or there is room for another.
    func canToggle(_ card: BoardCardContent) -> Bool {
        canPick && promotion.canToggle(card.id)
    }

    /// The read-only task a card opens, on its board.
    func target(for card: BoardCardContent) -> TaskTarget? {
        selectedBoardID.map { TaskTarget(taskID: card.id, boardID: $0) }
    }

    // MARK: Choosing

    /// Shows `boardID` on `column`, as the picker or a Now card asks. A board
    /// the list does not hold yet is checked against it when the list comes.
    func open(boardID: Int, column: BoardColumn = .backlog) async {
        if select(boardID: boardID, column: column) { await loadColumn() }
    }

    /// Chooses `boardID` on `column` and says whether its cards must be asked
    /// for, which `loadColumn()` then does. The router chooses at once, so
    /// the tab shows the board before its cards come.
    @discardableResult
    func select(boardID: Int, column: BoardColumn = .backlog) -> Bool {
        boardGone = false
        guard boardID != selectedBoardID || column != self.column || !hasColumnAnswer else { return false }

        selectedBoardID = boardID
        self.column = column
        clearColumn()
        return true
    }

    /// Shows the chosen board's `column`.
    func choose(_ column: BoardColumn) async {
        guard column != self.column || !hasColumnAnswer else { return }

        await show(column)
    }

    /// Closes the notice that the chosen board went.
    func dismissBoardGone() {
        boardGone = false
    }

    // MARK: Loading

    /// Asks for the boards, then the chosen board's column. When the list
    /// request fails, the list shown stays, or the cached one shows.
    func load() async {
        listRequests += 1
        let request = listRequests
        let asked = session
        guard let api else {
            hasAnswer = true
            return
        }

        let epoch = await cache?.epoch
        guard let boards = await Self.fetchBoards(using: api) else {
            await failList(asked: asked, request: request)
            await loadColumn()
            return
        }
        guard asked == session, request > shownListRequest else { return }

        showList(boards, request: request, fetchedAt: now(), fresh: true)
        await keep(boards, for: .boards, since: epoch)
        await loadColumn()
    }

    /// Asks for the next page of the shown column and adds its cards.
    func loadMore() async {
        guard let api, let page = nextPage, let boardID = selectedBoardID, !isLoadingMore else { return }

        let asked = session
        let column = column
        let request = shownColumnRequest
        isLoadingMore = true
        defer { isLoadingMore = false }

        guard
            case .page(let more) = await Self.fetchColumn(column, boardID: boardID, page: page, using: api),
            asked == session, request == shownColumnRequest, columnRequests == request
        else { return }

        let shown = Set(cards.map(\.id))
        cards += more.tasks.map(BoardCardContent.init).filter { !shown.contains($0.id) }
        nextPage = more.nextPage
    }

    /// Follows the connection until the caller stops, asking again when it
    /// comes back.
    func observe() async {
        for await state in connectivity.states() {
            let cameBack = !isOnline && state == .online
            isOnline = state == .online
            if cameBack { await load() }
        }
    }

    // MARK: Promoting

    /// Moves the picked cards to Ready, in the column's order (a pick from a
    /// page no longer shown goes last), then asks for the boards and the
    /// column again: their counts changed, and a card that someone else moved
    /// leaves the selection.
    func promote() async {
        guard canMove, let api, let boardID = selectedBoardID else { return }

        let shown = cards.map(\.id)
        let ids = shown.filter(promotion.isSelected) + promotion.selected.subtracting(shown).sorted()
        guard await promotion.promote(ids, boardID: boardID, using: api) else { return }

        await load()
        await reloadPicked()
    }

    /// Asks for the next pages while a pick is not shown, then lets go of the
    /// picks the whole column no longer holds. A page that fails or is
    /// overtaken leaves the picks as they are.
    private func reloadPicked() async {
        while let page = nextPage, !promotion.selected.isSubset(of: cards.map(\.id)) {
            await loadMore()
            guard nextPage != page else { return }
        }
        guard !columnLoadFailed, !promotion.selected.isSubset(of: cards.map(\.id)) else { return }

        promotion.keep(only: Set(cards.map(\.id)))
    }

    /// Drops everything shown, for a sign-out.
    func forget() {
        session += 1
        shownListRequest = listRequests
        shownColumnRequest = columnRequests
        boards = []
        groups = []
        selectedBoardID = nil
        column = .backlog
        clearColumn()
        boardGone = false
        listLoadFailed = false
        columnLoadFailed = false
        hasAnswer = false
        listFetchedAt = nil
    }

    // MARK: The list

    /// Shows a list: `fresh` from the server, or the cached one after a
    /// failure, which keeps the failure shown.
    private func showList(_ boards: Boards, request: Int, fetchedAt: Date, fresh: Bool) {
        shownListRequest = request
        self.boards = boards
        groups = BoardGroup.grouping(boards)
        listFetchedAt = fetchedAt
        listLoadFailed = !fresh
        hasAnswer = true
        settleSelection()
    }

    /// Keeps the chosen board while the list holds it. One the list no longer
    /// holds went while the person looked, so the notice says so; the first
    /// board in the picker's order shows in its place.
    private func settleSelection() {
        let ids = Set(boards.map(\.id))
        if let selectedBoardID, ids.contains(selectedBoardID) { return }

        if selectedBoardID != nil {
            boardGone = true
            clearColumn()
        }
        selectedBoardID = groups.first?.boards.first?.id
        column = .backlog
    }

    /// A failed list request is shown as the newest answer, so an older one
    /// that lands after it neither replaces the list nor clears the failure.
    private func failList(asked: Int, request: Int) async {
        guard asked == session, request > shownListRequest else { return }

        shownListRequest = request
        listLoadFailed = true
        guard !hasAnswer, let cached = try? await cache?.cached(.boards) else { return }
        guard asked == session, request == shownListRequest, !hasAnswer else { return }

        showList(cached.value, request: request, fetchedAt: cached.fetchedAt, fresh: false)
    }

    // MARK: The column

    private func show(_ column: BoardColumn) async {
        self.column = column
        clearColumn()
        await loadColumn()
    }

    private func clearColumn() {
        promotion.reset()
        cards = []
        nextPage = nil
        firstPageIDs = []
        hasColumnAnswer = false
        columnFetchedAt = nil
    }

    /// Asks for the first page of the chosen column. A 404 means the person
    /// can no longer read the board; a failure shows the cached column.
    func loadColumn() async {
        guard let api, let boardID = selectedBoardID else { return }

        columnRequests += 1
        let request = columnRequests
        let asked = session
        let column = column
        let key = CacheKey.boardColumn(boardID: boardID, column: column.rawValue)
        let epoch = await cache?.epoch

        let answer = await Self.fetchColumn(column, boardID: boardID, page: 1, using: api)
        guard asked == session, request > shownColumnRequest, boardID == selectedBoardID, column == self.column
        else { return }

        switch answer {
        case .page(let page):
            showColumn(page, request: request, fetchedAt: now(), fresh: true)
            await keep(page, for: key, since: epoch)
        case .gone:
            shownColumnRequest = request
            columnLoadFailed = false
            await vanish(boardID: boardID)
        case .failed:
            await failColumn(key, asked: asked, request: request, boardID: boardID, column: column)
        }
    }

    /// Shows a column's first page: `fresh` from the server, or the cached
    /// one after a failure, which keeps the failure shown.
    private func showColumn(_ page: Page, request: Int, fetchedAt: Date, fresh: Bool) {
        shownColumnRequest = request
        columnLoadFailed = !fresh
        cards = page.tasks.map(BoardCardContent.init)
        let firstPage = Set(cards.map(\.id))
        // A whole column shows every card left; otherwise only the cards that
        // left the first page are known to be gone, and a pick from a later
        // page stays until that page is asked for again.
        promotion.drop(page.nextPage == nil ? promotion.selected.subtracting(firstPage) : firstPageIDs.subtracting(firstPage))
        firstPageIDs = firstPage
        nextPage = page.nextPage
        hasColumnAnswer = true
        columnFetchedAt = fetchedAt
    }

    private func failColumn(
        _ key: CacheKey<Page>,
        asked: Int,
        request: Int,
        boardID: Int,
        column: BoardColumn
    ) async {
        // `loadColumn()` checked that this is the newest answer for the
        // column shown; it is shown as such, so an older one cannot clear it.
        shownColumnRequest = request
        columnLoadFailed = true
        let cached = try? await cache?.cached(key)
        guard
            let cached,
            asked == session, request == shownColumnRequest,
            boardID == selectedBoardID, column == self.column
        else { return }

        showColumn(cached.value, request: request, fetchedAt: cached.fetchedAt, fresh: false)
    }

    /// The board went: its cached columns go too, so none reopens offline,
    /// and it leaves the picker and the saved list. The next board in the
    /// picker's order shows in its place; the list itself is asked for again
    /// at the next refresh, so a board that went is never asked for in a loop.
    /// The saved list keeps its own fetch time, so offline it does not read
    /// as fetched just now.
    private func vanish(boardID: Int) async {
        boardGone = true
        clearColumn()
        for column in BoardColumn.allCases {
            try? await cache?.forget(.boardColumn(boardID: boardID, column: column.rawValue))
        }
        let epoch = await cache?.epoch
        boards.removeAll { $0.id == boardID }
        groups = BoardGroup.grouping(boards)
        selectedBoardID = groups.first?.boards.first?.id
        column = .backlog
        await keep(boards, for: .boards, fetchedAt: listFetchedAt, since: epoch)
        await loadColumn()
    }

    // MARK: Helpers

    /// Saves an answer for offline use. One that set out before a sign-out is
    /// refused, and a cache that cannot be written only costs the copy.
    private func keep<Value: Codable & Sendable>(
        _ value: Value,
        for key: CacheKey<Value>,
        fetchedAt: Date? = nil,
        since epoch: Cache.Epoch?
    ) async {
        guard let cache, let epoch else { return }

        _ = try? await cache.store(value, for: key, fetchedAt: fetchedAt, since: epoch)
    }

    private enum ColumnAnswer: Sendable {
        case page(Page)
        /// 404: the board is not one the person can read.
        case gone
        case failed
    }

    private nonisolated static func fetchBoards(using api: any StrideAPI) async -> Boards? {
        guard
            case .ok(let response) = try? await api.listMyBoards(),
            let boards = try? response.body.json.data
        else { return nil }

        return boards
    }

    private nonisolated static func fetchColumn(
        _ column: BoardColumn,
        boardID: Int,
        page: Int,
        using api: any StrideAPI
    ) async -> ColumnAnswer {
        let answer = try? await api.getMyBoardColumn(
            path: .init(id: boardID, name: column.rawValue),
            query: .init(page: page)
        )
        switch answer {
        case .ok(let response):
            guard let page = try? response.body.json.data else { return .failed }
            return .page(page)
        case .notFound:
            return .gone
        default:
            return .failed
        }
    }
}
