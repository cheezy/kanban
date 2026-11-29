import Foundation
import Observation
import StrideKit

/// What the Goals side of the Agents tab shows: every goal on the boards the
/// person can see, across their workspaces, under one of three filters, each
/// with its count. It asks `GET /api/me/goals` for the chosen filter, keeps
/// each filter's rows apart in the server's order, newest first, asks for the
/// next page on Show more, and keeps each filter's first page in the cache,
/// which shows with its fetch time while offline. A pull to refresh asks for
/// the chosen filter again.
@MainActor
@Observable
final class GoalsModel {
    typealias List = Components.Schemas.MeGoalList
    typealias Counts = Components.Schemas.MeGoalFilterCounts

    private(set) var filter: GoalsFilter = .open
    private(set) var pages: [GoalsFilter: GoalsPage] = [:]
    /// How many goals each filter matches, from the newest answer of any
    /// filter.
    private(set) var filterCounts: Counts?
    private(set) var isOnline = true
    /// The filters whose last request failed, so what shows may be out of date.
    private(set) var failedFilters: Set<GoalsFilter> = []
    /// The filters whose Show more is on its way.
    private(set) var loadingMore: Set<GoalsFilter> = []

    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let connectivity: Connectivity
    @ObservationIgnored private let now: @Sendable () -> Date

    /// Bumped by each request of any filter, and by `forget()`, so an older
    /// answer that lands after a newer one, or after a sign-out, never
    /// replaces what shows.
    @ObservationIgnored private var requests = 0
    /// The request whose answer each filter shows, or the sign-out after
    /// which nothing older shows.
    @ObservationIgnored private var shownRequests: [GoalsFilter: Int] = [:]
    /// The request whose counts show.
    @ObservationIgnored private var countsRequest = 0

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

    var filters: [GoalsFilter] { GoalsFilter.allCases }

    /// The chosen filter's rows, newest first.
    var rows: [GoalsRow] { pages[filter]?.rows ?? [] }

    /// The chosen filter has an answer, live or cached.
    var hasAnswer: Bool { pages[filter] != nil }

    /// Offline, or the server could not be reached for the chosen filter.
    var isOffline: Bool { !isOnline || failedFilters.contains(filter) }

    var offlineBanner: OfflineBannerContent? {
        guard isOffline, let fetchedAt = pages[filter]?.fetchedAt else { return nil }

        return OfflineBannerContent(fetchedAt: fetchedAt)
    }

    var state: GoalsState {
        if !rows.isEmpty { return .list }
        if !hasAnswer { return isOffline ? .nothingSaved : .loading }
        return .empty
    }

    /// The chosen filter has a page after the ones shown.
    var canShowMore: Bool { pages[filter]?.nextPage != nil }

    /// The chosen filter's Show more is on its way, so its button waits.
    /// Another filter's leaves it free.
    var isLoadingMore: Bool { loadingMore.contains(filter) }

    /// The count a filter's chip shows, once any answer has come.
    func count(for filter: GoalsFilter) -> Int? {
        filterCounts.map(filter.count(in:))
    }

    /// The count the switch's Goals segment shows: the open goals, as the
    /// default filter does.
    var count: Int? { count(for: .open) }

    // MARK: Loading

    /// Shows another filter, and asks for it.
    func select(_ filter: GoalsFilter) async {
        guard filter != self.filter else { return }

        self.filter = filter
        await load()
    }

    /// Asks the server for the chosen filter's first page, and keeps it. When
    /// the request fails, the rows shown stay, or the cached ones show if
    /// nothing does yet.
    func load() async {
        let filter = filter
        requests += 1
        let request = requests
        guard let api else {
            pages[filter] = GoalsPage(rows: [], nextPage: nil, fetchedAt: now())
            return
        }

        let epoch = await cache?.epoch
        guard let list = await Self.fetch(filter, page: 1, using: api) else {
            await fail(filter, request: request)
            return
        }
        guard isNewest(request, for: filter) else { return }

        show(list, for: filter, fetchedAt: now(), request: request, liveCounts: true)
        await keep(list, for: filter, since: epoch)
    }

    /// Asks for the chosen filter's next page and adds its goals, leaving out
    /// any already shown. A page that lands after a newer first page of the
    /// filter showed, or after a sign-out, is dropped; one that lands while
    /// a newer first page is on its way is added, and that page replaces it.
    func loadMore() async {
        let filter = filter
        guard let api, let next = pages[filter]?.nextPage, !loadingMore.contains(filter) else { return }

        let request = shownRequests[filter, default: 0]
        loadingMore.insert(filter)
        defer { loadingMore.remove(filter) }

        guard
            let more = await Self.fetch(filter, page: next, using: api),
            request == shownRequests[filter, default: 0],
            var page = pages[filter]
        else { return }

        let shown = Set(page.rows.map(\.id))
        page.rows += more.goals.map(GoalsRow.init).filter { !shown.contains($0.id) }
        page.nextPage = more.nextPage
        pages[filter] = page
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

    /// Drops everything shown and goes back to the default filter, for a
    /// sign-out.
    func forget() {
        requests += 1
        shownRequests = Dictionary(uniqueKeysWithValues: GoalsFilter.allCases.map { ($0, requests) })
        countsRequest = requests
        filter = .open
        pages = [:]
        filterCounts = nil
        failedFilters = []
        // `loadingMore` stays: a Show more on its way clears its filter when
        // it lands, and its page is dropped, so a second one never sets out
        // beside it.
    }

    // MARK: Helpers

    /// The answer is newer than the one the filter shows and the last sign-out.
    private func isNewest(_ request: Int, for filter: GoalsFilter) -> Bool {
        request > shownRequests[filter, default: 0]
    }

    /// Shows a filter's first page. A live answer's counts replace older
    /// ones; a cached answer's only fill in counts nothing has given yet.
    private func show(_ list: List, for filter: GoalsFilter, fetchedAt: Date, request: Int, liveCounts: Bool) {
        shownRequests[filter] = request
        pages[filter] = GoalsPage(rows: list.goals.map(GoalsRow.init), nextPage: list.nextPage, fetchedAt: fetchedAt)
        failedFilters.remove(filter)
        if liveCounts {
            guard request > countsRequest else { return }
            countsRequest = request
            filterCounts = list.filters
        } else if filterCounts == nil {
            filterCounts = list.filters
        }
    }

    /// A failure after a newer answer showed says nothing about the rows shown.
    private func fail(_ filter: GoalsFilter, request: Int) async {
        guard isNewest(request, for: filter) else { return }

        failedFilters.insert(filter)
        guard pages[filter] == nil, let cached = try? await cache?.cached(.goals(filter: filter.query)) else { return }
        guard isNewest(request, for: filter) else { return }

        show(cached.value, for: filter, fetchedAt: cached.fetchedAt, request: request, liveCounts: false)
        failedFilters.insert(filter)
    }

    /// Saves the first page for offline use. One that set out before a
    /// sign-out is refused, and a cache that cannot be written only costs the
    /// offline copy.
    private func keep(_ list: List, for filter: GoalsFilter, since epoch: Cache.Epoch?) async {
        guard let cache, let epoch else { return }

        _ = try? await cache.store(list, for: .goals(filter: filter.query), since: epoch)
    }

    private nonisolated static func fetch(_ filter: GoalsFilter, page: Int, using api: any StrideAPI) async -> List? {
        guard
            case .ok(let response) = try? await api.listMyGoals(query: .init(filter: filter.query, page: page)),
            let list = try? response.body.json.data
        else { return nil }

        return list
    }
}
