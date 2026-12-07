import Foundation
import Observation
import StrideKit

/// What the Boards tab shows: every board the API returns, grouped for the
/// picker by workspace, then Personal, then shared (design 5.1), and one
/// column of the chosen board at a time. The phone has no current workspace,
/// so it shows only and all the boards the server lists. Each answer is kept
/// in the cache and shown with its fetch time while offline. A column the
/// server no longer lets the person read (a 404) says the board is no longer
/// shared, forgets the board's cached columns and takes it out of the list;
/// the list is asked for again at the next refresh or column chosen.
/// On a Backlog the person may change, cards and goals can be picked and
/// moved to Ready (`promotion`; a goal moves all its Backlog tasks, W3034);
/// another board or column drops the selection. A column's chip
/// counts the total its own page brought, and choosing a column asks for the
/// list again, so every chip follows the cards while agents move tasks (D496).
@MainActor
@Observable
final class BoardsModel {
    typealias Boards = [Components.Schemas.MeBoard]
    typealias Page = Components.Schemas.MeColumnPage

    private(set) var groups: [BoardGroup] = []
    private(set) var selectedBoardID: Int?
    private(set) var column: BoardColumn = .backlog
    private(set) var cards: [BoardCardContent] = []
    /// The pages' goals, and the cards set under them, both set by `setColumn` (W3033).
    private var goals: [BoardGoalContent] = []
    private(set) var grouped = BoardColumnSections(cards: [], goals: [])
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
    /// The Backlog cards and goals picked to move to Ready.
    let promotion = BoardPromotion()
    /// The totals the column pages brought, which the chips show in place of
    /// older list counts.
    private var columnTotals = BoardColumnTotals()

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
    /// Numbers list and column requests in one order, so a column's total and
    /// the list's counts can tell which set out last.
    @ObservationIgnored private var asks = 0
    /// Counts the times a list chose the board shown (the first board, or the
    /// next after one it no longer holds), so `loadShown()` asks for that
    /// board's column only then.
    @ObservationIgnored private var listMoves = 0
    /// The column requests sent when a list last chose the board shown, so
    /// `loadShown()` asks for its column only while no other call has.
    @ObservationIgnored private var columnsAskedAtMove = 0
    /// The boards a column's 404 took away, each with the last list request
    /// sent before it went, so a list that set out earlier and lands later,
    /// or a saved list, never puts it back.
    @ObservationIgnored private var goneBoards: [Int: Int] = [:]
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
        boards.first { $0.id == selectedBoardID }.map { board in
            BoardHeaderContent(board, totals: columnTotals.totals(of: board.id))
        }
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

    /// Move N to Ready can be tapped: a card or goal is picked, the device
    /// is online and no promote is on its way.
    var canMove: Bool {
        showsPromoteBar && !isOffline && !promotion.isPromoting
    }

    /// The card's check can be tapped: the cards can be picked, no promote
    /// is on its way, the card's goal is not picked, and the card is picked
    /// or there is room for another.
    func canToggle(_ card: BoardCardContent) -> Bool {
        canPick && promotion.canToggle(card.id, goal: card.parentID)
    }

    /// The goal's check can be tapped: the cards can be picked, no promote is
    /// on its way, and the goal is picked or there is room for it once its
    /// picked cards are let go.
    func canToggle(_ goal: BoardGoalContent) -> Bool {
        canPick && promotion.canToggleGoal(goal.id, tasks: grouped.taskIDs(of: goal.id))
    }

    /// Picks the goal, letting go of its cards picked on their own, or puts
    /// it back.
    func toggle(_ goal: BoardGoalContent) {
        guard canToggle(goal) else { return }

        promotion.toggleGoal(goal.id, tasks: grouped.taskIDs(of: goal.id))
    }

    /// The read-only task a card opens, on its board.
    func target(for card: BoardCardContent) -> TaskTarget? {
        selectedBoardID.map { TaskTarget(taskID: card.id, boardID: $0) }
    }

    // MARK: Choosing

    /// Shows `boardID` on `column`, as the picker or a Now card asks. A board
    /// the list does not hold yet is checked against it when the list comes.
    func open(boardID: Int, column: BoardColumn = .backlog) async {
        if select(boardID: boardID, column: column) { await loadShown() }
    }

    /// Asks for the chosen board's column and the list beside it, after the
    /// router's `select(boardID:column:)`.
    func loadSelected() async {
        await loadShown()
    }

    /// Chooses `boardID` on `column` and says whether its cards must be asked
    /// for, which `loadSelected()` then does. The router chooses at once, so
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
        guard await loadList(askForList()) else { return }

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
        let added = more.tasks.map(BoardCardContent.init).filter { !shown.contains($0.id) }
        setColumn(cards: cards + added, goals: goals + more.goals.map(BoardGoalContent.init))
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

    /// Moves the picked cards and goals to Ready, in the column's order (a
    /// pick from a page no longer shown goes last), then asks for the boards
    /// and the column again: their counts changed, and a card or goal that
    /// someone else moved leaves the selection.
    func promote() async {
        guard canMove, let api, let boardID = selectedBoardID else { return }

        let shown = cards.map(\.id)
        let shownGoals = grouped.goalIDs
        guard await promotion.promote(shown: shown, shownGoals: shownGoals, boardID: boardID, using: api)
        else { return }

        await load()
        await reloadPicked()
    }

    /// Asks for the next pages while a pick is not shown, then lets go of the
    /// picks the whole column no longer holds: a card no longer in it, or a
    /// goal with no card left in it. A page that fails or is overtaken leaves
    /// the picks as they are.
    private func reloadPicked() async {
        while let page = nextPage, !allPicksShown {
            await loadMore()
            guard nextPage != page else { return }
        }
        guard !columnLoadFailed, !allPicksShown else { return }

        promotion.keep(only: Set(cards.map(\.id)), goals: Set(grouped.goalIDs))
    }

    /// Every picked card and goal is on the loaded pages.
    private var allPicksShown: Bool {
        promotion.selected.isSubset(of: cards.map(\.id)) && promotion.goals.isSubset(of: grouped.goalIDs)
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
        columnTotals = BoardColumnTotals()
        goneBoards = [:]
    }

    // MARK: The list

    /// Numbers a list request before it sets out, in the list's order and in
    /// the order list and column requests share, under the current session.
    private func askForList() -> (request: Int, ask: Int, session: Int) {
        listRequests += 1
        return (listRequests, nextAsk(), session)
    }

    /// Asks for the boards, numbered by `askForList()`, and says whether the
    /// column should be asked for next: true after a list shown and after any
    /// failed one, as `load()` always did; false when a shown list's answer
    /// came after a newer list's, when either came after a sign-out, or with
    /// no client.
    private func loadList(_ numbers: (request: Int, ask: Int, session: Int)) async -> Bool {
        let (request, ask, asked) = numbers
        guard let api else {
            hasAnswer = true
            return false
        }

        let epoch = await cache?.epoch
        guard let boards = await Self.fetchBoards(using: api) else {
            await failList(asked: asked, request: request)
            return asked == session
        }
        guard asked == session, request > shownListRequest else { return false }

        showList(boards, request: request, ask: ask, fetchedAt: now())
        await keep(self.boards, for: .boards, since: epoch)
        return true
    }

    /// Shows a list: fresh from the server, when it set out as number `ask`,
    /// or the cached one after a failure (no `ask`), which keeps the failure
    /// shown and leaves the column totals, newer than a saved list. A board
    /// a column's 404 took away after a fresh list set out stays out of it,
    /// and out of a saved list, which is older than any 404.
    private func showList(_ boards: Boards, request: Int, ask: Int? = nil, fetchedAt: Date) {
        let fresh = ask != nil
        if let ask { columnTotals.showList(ask: ask) }
        shownListRequest = request
        self.boards = boards.filter { board in goneBoards[board.id].map { fresh && request > $0 } ?? true }
        goneBoards = goneBoards.filter { $0.value > request }
        groups = BoardGroup.grouping(self.boards)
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
        listMoves += 1
        columnsAskedAtMove = columnRequests
        selectedBoardID = groups.first?.boards.first?.id
        column = .backlog
    }

    /// A failed list request is shown as the newest answer, so an older one
    /// that lands after it neither replaces the list nor clears the failure.
    private func failList(asked: Int, request: Int) async {
        guard asked == session, request > shownListRequest else { return }

        shownListRequest = request
        listLoadFailed = true
        guard !hasAnswer else { return }

        let epoch = await cache?.epoch
        guard let cached = try? await cache?.cached(.boards) else { return }
        guard asked == session, request == shownListRequest, !hasAnswer else { return }

        showList(cached.value, request: request, fetchedAt: cached.fetchedAt)
        // A board a column's 404 took away before this list showed leaves
        // the saved list too, which keeps its own fetch time.
        if boards.count < cached.value.count {
            await keep(boards, for: .boards, fetchedAt: cached.fetchedAt, since: epoch)
        }
    }

    // MARK: The column

    /// Shows the chosen board's `column`.
    private func show(_ column: BoardColumn) async {
        self.column = column
        clearColumn()
        await loadShown()
    }

    /// Asks for the chosen column and the list beside it, so the other chips'
    /// counts follow too. The list is numbered first, so the column's own
    /// total outranks the list's count for it whichever lands last. A list
    /// that moves the selection, as when the board went, has the new board's
    /// column asked for, unless a column was asked for since: a board the
    /// person opened meanwhile, another call that saw the same move and asked
    /// first, or a
    /// 404 that already showed the next board, asked for its own.
    private func loadShown() async {
        let moves = listMoves
        let numbers = askForList()
        async let listShown = loadList(numbers)
        await loadColumn()
        if await listShown, listMoves != moves, columnRequests == columnsAskedAtMove { await loadColumn() }
    }

    /// Replaces the column's cards and goals together and groups them once,
    /// so no grouping pairs one column's cards with another's goals (W3033).
    private func setColumn(cards: [BoardCardContent], goals: [BoardGoalContent]) {
        self.cards = cards
        self.goals = goals
        grouped = BoardColumnSections(cards: cards, goals: goals)
        promotion.absorb(cards)
    }

    private func clearColumn() {
        promotion.reset()
        setColumn(cards: [], goals: [])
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
        let ask = nextAsk()
        let asked = session
        let column = column
        let key = CacheKey.boardColumn(boardID: boardID, column: column.rawValue)
        let epoch = await cache?.epoch

        let answer = await Self.fetchColumn(column, boardID: boardID, page: 1, using: api)
        guard asked == session, request > shownColumnRequest, boardID == selectedBoardID, column == self.column
        else { return }

        switch answer {
        case .page(let page):
            columnTotals.record(page.total, column: column, boardID: boardID, ask: ask)
            showColumn(page, request: request, fetchedAt: now(), fresh: true)
            await keep(page, for: key, since: epoch)
        case .gone:
            shownColumnRequest = request
            columnLoadFailed = false
            await vanish(boardID: boardID, since: epoch)
        case .failed:
            await failColumn(key, asked: asked, request: request, boardID: boardID, column: column)
        }
    }

    /// Shows a column's first page: `fresh` from the server, or the cached
    /// one after a failure, which keeps the failure shown.
    private func showColumn(_ page: Page, request: Int, fetchedAt: Date, fresh: Bool) {
        shownColumnRequest = request
        columnLoadFailed = !fresh
        setColumn(cards: page.tasks.map(BoardCardContent.init), goals: page.goals.map(BoardGoalContent.init))
        let firstPage = Set(cards.map(\.id))
        // A whole column shows every card left; otherwise only the cards that
        // left the first page are known to be gone, and a pick from a later
        // page stays until that page is asked for again.
        // A goal is known to be gone only when the whole column shows no card
        // of it.
        promotion.drop(
            page.nextPage == nil ? promotion.selected.subtracting(firstPage) : firstPageIDs.subtracting(firstPage),
            goals: page.nextPage == nil ? promotion.goals.subtracting(grouped.goalIDs) : []
        )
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
    /// picker's order shows in its place, or, before any list has shown, the
    /// one the list chooses when it comes; the list itself is asked for again
    /// at the next refresh, so a board that went is never asked for in a loop.
    /// The saved list keeps its own fetch time, so offline it does not read
    /// as fetched just now. A list that lands, or a board the person opens,
    /// while the cache forgets has chosen the board shown already, and asked
    /// for its column, so this leaves the selection to it. The list is saved
    /// under the `epoch` read before the 404's request went out, so a wipe
    /// at any point since, as a sign-out makes before it forgets the model,
    /// keeps the last person's boards out of the wiped cache.
    private func vanish(boardID: Int, since epoch: Cache.Epoch?) async {
        let asked = session
        goneBoards[boardID] = listRequests
        boardGone = true
        clearColumn()
        for column in BoardColumn.allCases {
            try? await cache?.forget(.boardColumn(boardID: boardID, column: column.rawValue))
        }
        guard asked == session else { return }

        let stillShown = selectedBoardID == boardID
        boards.removeAll { $0.id == boardID }
        groups = BoardGroup.grouping(boards)
        if stillShown {
            selectedBoardID = groups.first?.boards.first?.id
            column = .backlog
        }
        // Before any list shows there is none to save, and the saved one,
        // with its other boards, stays. Nor is there a next board to show:
        // the list that comes chooses one and asks for its column.
        guard hasAnswer else { return }

        // The next board's column is asked for beside the save, numbered
        // before either suspends, so no list or choice comes between them.
        let shown = boards
        let fetchedAt = listFetchedAt
        async let saved: Void = keep(shown, for: .boards, fetchedAt: fetchedAt, since: epoch)
        if stillShown { await loadColumn() }
        await saved
    }

    // MARK: Helpers

    /// The next number in the one order of list and column requests.
    private func nextAsk() -> Int {
        asks += 1
        return asks
    }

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
