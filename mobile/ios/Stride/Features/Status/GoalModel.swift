import Foundation
import Observation
import StrideKit

/// What the Goal screen shows of one goal: its header and its tasks grouped
/// by column. It asks `GET /api/me/goals/:id`, keeps each answer in the
/// cache, which holds the last 20 goals opened, and shows the cached goal
/// with its fetch time while offline. A 404 (the goal was archived or
/// deleted while the screen was open, or its board is no longer the
/// person's) clears what shows and forgets the cached copy, so no detail
/// shows after it, and the screen offers Goals instead.
@MainActor
@Observable
final class GoalModel {
    let goalID: Int

    private(set) var content: GoalDetailContent?
    /// When the shown goal was fetched, for the offline banner.
    private(set) var fetchedAt: Date?
    private(set) var isOnline = true
    /// The last request failed, so what shows may be out of date.
    private(set) var lastLoadFailed = false
    /// The server answered 404: the goal is gone, or the person cannot see it.
    private(set) var isGone = false

    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let connectivity: Connectivity
    @ObservationIgnored private let now: @Sendable () -> Date

    /// Numbers each request, so an answer that set out before the one shown
    /// never replaces it, whichever arrives first.
    @ObservationIgnored private var requests = 0
    @ObservationIgnored private var shownRequest = 0

    init(
        goalID: Int,
        api: (any StrideAPI)?,
        cache: Cache? = nil,
        connectivity: Connectivity = .system,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.goalID = goalID
        self.api = api
        self.cache = cache
        self.connectivity = connectivity
        self.now = now
    }

    // MARK: What the screen shows

    /// Offline, or the server could not be reached.
    var isOffline: Bool { !isOnline || lastLoadFailed }

    var offlineBanner: OfflineBannerContent? {
        guard isOffline, let fetchedAt, content != nil else { return nil }

        return OfflineBannerContent(fetchedAt: fetchedAt)
    }

    var state: GoalScreenState {
        if isGone { return .gone }
        if content != nil { return .goal }
        return isOffline ? .nothingSaved : .loading
    }

    /// The bar's title: the goal's identifier once it shows, else "Goal".
    func title(in locale: Locale) -> String {
        guard state == .goal, let content else { return LocalizedStringResource.goalTitle.resolved(in: locale) }

        return content.identifier
    }

    // MARK: Loading

    /// Asks the server for the goal, and keeps it. When the request fails,
    /// the goal shown stays, or the cached one shows if nothing does yet.
    func load() async {
        requests += 1
        let request = requests
        guard let api else { return }

        let epoch = await cache?.epoch
        let answer = await Self.fetch(goalID, using: api)
        guard request > shownRequest else { return }

        switch answer {
        case .goal(let detail):
            shownRequest = request
            show(detail, fetchedAt: now())
            await keep(detail, since: epoch)
        case .gone:
            shownRequest = request
            await forget()
        case .failed:
            await fail(request: request)
        case .cancelled:
            // The screen went before the answer came, say for a push; that
            // says nothing about the connection.
            return
        }
    }

    /// Follows the connection until the caller stops, asking again when it
    /// comes back so a goal that changed while offline shows its new state.
    func observe() async {
        for await state in connectivity.states() {
            let cameBack = !isOnline && state == .online
            isOnline = state == .online
            if cameBack { await load() }
        }
    }

    // MARK: Helpers

    private func show(_ detail: Components.Schemas.MeGoalDetail, fetchedAt: Date) {
        content = GoalDetailContent(detail)
        self.fetchedAt = fetchedAt
        lastLoadFailed = false
        isGone = false
    }

    /// A 404: what shows goes, and so does the cached copy, so the goal
    /// never reopens offline.
    private func forget() async {
        isGone = true
        content = nil
        fetchedAt = nil
        lastLoadFailed = false
        try? await cache?.forget(.goal(id: goalID))
    }

    /// A failure says nothing about a goal already shown, or one gone. The
    /// checks follow the cache read, since another answer may have shown the
    /// goal, or found it gone, while it ran.
    private func fail(request: Int) async {
        lastLoadFailed = true
        let cached = try? await cache?.cached(.goal(id: goalID))
        guard let cached, request > shownRequest, content == nil, !isGone else { return }

        shownRequest = request
        show(cached.value, fetchedAt: cached.fetchedAt)
        lastLoadFailed = true
    }

    /// Saves the goal for offline use. One that set out before a sign-out is
    /// refused, and a cache that cannot be written only costs the copy. A
    /// later 404's forget reaches the cache actor after this store, because
    /// both calls come from this main-actor model at the same priority, which
    /// the actor runs in the order sent.
    private func keep(_ detail: Components.Schemas.MeGoalDetail, since epoch: Cache.Epoch?) async {
        guard let cache, let epoch else { return }

        _ = try? await cache.store(detail, for: .goal(id: goalID), since: epoch)
    }

    private enum Answer: Sendable {
        case goal(Components.Schemas.MeGoalDetail)
        /// 404: the goal is gone, or the person cannot see its board.
        case gone
        case failed
        /// The caller stopped waiting, so no answer came.
        case cancelled
    }

    /// An answer that cannot be read, whether the call threw or its body did
    /// not decode, is a failure, never a 404. A call that threw because its
    /// task was cancelled is neither.
    private nonisolated static func fetch(_ goalID: Int, using api: any StrideAPI) async -> Answer {
        do {
            switch try await api.getMyGoal(path: .init(id: goalID)) {
            case .ok(let response):
                return .goal(try response.body.json.data)
            case .notFound:
                return .gone
            default:
                return .failed
            }
        } catch {
            return Task.isCancelled ? .cancelled : .failed
        }
    }
}
