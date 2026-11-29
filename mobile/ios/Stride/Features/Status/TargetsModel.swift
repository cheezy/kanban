import Foundation
import Observation
import StrideKit

/// What the Targets side of the Agents tab shows: a count of the person's
/// targets in each status, and one row per target in the server's order,
/// soonest target date first. Each status is the one the server worked out,
/// never one the app computes. It asks `GET /api/me/targets`, keeps each
/// answer in the cache, and shows the cached list with its fetch time while
/// offline. A pull to refresh asks again and replaces what it shows.
@MainActor
@Observable
final class TargetsModel {
    typealias Target = Components.Schemas.MeTarget

    private(set) var rows: [TargetRow] = []
    /// When the shown list was fetched, for the offline banner.
    private(set) var fetchedAt: Date?
    private(set) var isOnline = true
    /// The last request failed, so what shows may be out of date.
    private(set) var lastLoadFailed = false
    private(set) var hasAnswer = false

    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let connectivity: Connectivity
    @ObservationIgnored private let now: @Sendable () -> Date

    /// Bumped by each request, so an older answer that lands after a newer
    /// one never replaces it.
    @ObservationIgnored private var requests = 0
    /// The request whose answer shows.
    @ObservationIgnored private var shownRequest = 0
    /// Bumped by `forget()`, so an answer that set out before it is dropped.
    @ObservationIgnored private var session = 0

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
    var isOffline: Bool { !isOnline || lastLoadFailed }

    var offlineBanner: OfflineBannerContent? {
        guard isOffline, let fetchedAt else { return nil }

        return OfflineBannerContent(fetchedAt: fetchedAt)
    }

    var state: TargetsState {
        if !rows.isEmpty { return .list }
        if !hasAnswer { return isOffline ? .nothingSaved : .loading }
        return .empty
    }

    /// How many targets are in each status, in the order the header's tiles
    /// show them. A status this version does not know is in none.
    var statusCounts: [TargetStatusCount] {
        TargetStatus.allCases.map { status in
            TargetStatusCount(status: status, count: rows.count(where: { $0.status == status }))
        }
    }

    /// The tiles as the header lays them out: all four in one row, or one
    /// to a row at the accessibility sizes, where two to a row broke German
    /// "Gefährdet" and "Abgeschlossen" mid-word on the iPhone and the iPad.
    func statusTileRows(atAccessibilitySize: Bool) -> [[TargetStatusCount]] {
        let counts = statusCounts
        let perRow = atAccessibilitySize ? 1 : counts.count
        return stride(from: 0, to: counts.count, by: perRow).map { Array(counts[$0..<min($0 + perRow, counts.count)]) }
    }

    /// "Targets · 1 at risk", above the tiles.
    var heading: LocalizedStringResource {
        .targetsAtRiskCount(count: rows.count(where: { $0.status == .atRisk }))
    }

    /// The count the switch's Targets segment shows, once the list is known.
    var count: Int? { hasAnswer ? rows.count : nil }

    // MARK: Loading

    /// Asks the server for the list, and keeps it. When the request fails,
    /// the list shown stays, or the cached one shows if nothing does yet.
    func load() async {
        let asked = session
        requests += 1
        let request = requests
        guard let api else {
            hasAnswer = true
            return
        }

        let epoch = await cache?.epoch
        guard let targets = await Self.fetch(using: api) else {
            await fail(asked: asked, request: request)
            return
        }
        guard asked == session, request > shownRequest else { return }

        show(targets, fetchedAt: now(), request: request)
        await keep(targets, since: epoch)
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

    /// Drops everything shown, for a sign-out.
    func forget() {
        session += 1
        shownRequest = requests
        rows = []
        fetchedAt = nil
        lastLoadFailed = false
        hasAnswer = false
    }

    // MARK: Helpers

    private func show(_ targets: [Target], fetchedAt: Date, request: Int) {
        shownRequest = request
        rows = targets.map(TargetRow.init)
        self.fetchedAt = fetchedAt
        lastLoadFailed = false
        hasAnswer = true
    }

    /// A failure after a newer answer showed says nothing about the list shown.
    private func fail(asked: Int, request: Int) async {
        guard asked == session, request > shownRequest else { return }

        lastLoadFailed = true
        guard !hasAnswer, let cached = try? await cache?.cached(.targets) else { return }
        guard asked == session, request > shownRequest else { return }

        show(cached.value, fetchedAt: cached.fetchedAt, request: request)
        lastLoadFailed = true
    }

    /// Saves the list for offline use. One that set out before a sign-out is
    /// refused, and a cache that cannot be written only costs the offline copy.
    private func keep(_ targets: [Target], since epoch: Cache.Epoch?) async {
        guard let cache, let epoch else { return }

        _ = try? await cache.store(targets, for: .targets, since: epoch)
    }

    private nonisolated static func fetch(using api: any StrideAPI) async -> [Target]? {
        guard
            case .ok(let response) = try? await api.listMyTargets(),
            let list = try? response.body.json.data
        else { return nil }

        return list.targets
    }
}
