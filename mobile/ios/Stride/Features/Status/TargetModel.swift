import Foundation
import Observation
import StrideKit

/// What the Target screen shows of one target the person may view: its
/// owner, or a read-only viewer who can reach the board of every member
/// goal. It asks `GET /api/me/targets/:id`, shows and keeps every 200 answer
/// in the cache, owner or not, which holds the last 20 targets opened, and
/// shows the cached target with its fetch time while offline. The API
/// answers 404 to anyone who may not view the target, so a 404 (the person
/// lost access while the screen was open, or the target is gone) clears what
/// shows and forgets the cached copy, so no detail shows after it, and the
/// screen offers Goals instead.
@MainActor
@Observable
final class TargetModel {
    let targetID: Int

    private(set) var content: TargetDetailContent?
    /// When the shown target was fetched, for the offline banner.
    private(set) var fetchedAt: Date?
    private(set) var isOnline = true
    /// The last request failed, so what shows may be out of date.
    private(set) var lastLoadFailed = false
    /// The server answered 404: the person may not view the target, or it
    /// is gone.
    private(set) var isNotFound = false

    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let connectivity: Connectivity
    @ObservationIgnored private let now: @Sendable () -> Date

    /// Numbers each request, so an answer that set out before the one shown
    /// never replaces it, whichever arrives first.
    @ObservationIgnored private var requests = 0
    @ObservationIgnored private var shownRequest = 0

    init(
        targetID: Int,
        api: (any StrideAPI)?,
        cache: Cache? = nil,
        connectivity: Connectivity = .system,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.targetID = targetID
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

    var state: TargetScreenState {
        if isNotFound { return .notFound }
        if content != nil { return .target }
        return isOffline ? .nothingSaved : .loading
    }

    /// The target's page on the web, only ever on the Stride server: where
    /// its owner edits it, assigns goals or archives it, and where a
    /// read-only viewer reads it.
    var webTargetURL: URL? {
        let url = StrideWeb.target(id: targetID)
        return StrideWeb.isStridePage(url) ? url : nil
    }

    /// The bar's Open on the web button shows: only while the target does,
    /// and only for a page on the Stride server.
    var showsWebLink: Bool { state == .target && webTargetURL != nil }

    // MARK: Loading

    /// Asks the server for the target, and keeps it. When the request fails,
    /// the target shown stays, or the cached one shows if nothing does yet.
    func load() async {
        requests += 1
        let request = requests
        guard let api else { return }

        let epoch = await cache?.epoch
        let answer = await Self.fetch(targetID, using: api)
        guard request > shownRequest else { return }

        switch answer {
        case .target(let detail):
            shownRequest = request
            show(detail, fetchedAt: now())
            await keep(detail, since: epoch)
        case .notFound:
            shownRequest = request
            await refuse()
        case .failed:
            await fail(request: request)
        }
    }

    /// Follows the connection until the caller stops, asking again when it
    /// comes back so a target that changed while offline shows its new state.
    func observe() async {
        for await state in connectivity.states() {
            let cameBack = !isOnline && state == .online
            isOnline = state == .online
            if cameBack { await load() }
        }
    }

    // MARK: Helpers

    private func show(_ detail: Components.Schemas.MeTargetDetail, fetchedAt: Date) {
        content = TargetDetailContent(detail)
        self.fetchedAt = fetchedAt
        lastLoadFailed = false
        isNotFound = false
    }

    /// A 404: what shows goes, and so does the cached copy, so it never
    /// reopens offline.
    private func refuse() async {
        isNotFound = true
        content = nil
        fetchedAt = nil
        lastLoadFailed = false
        try? await cache?.forget(.target(id: targetID))
    }

    /// A failure says nothing about a target already shown, or one refused.
    /// The checks follow the cache read, since another answer may have shown
    /// the target, or refused it, while it ran.
    private func fail(request: Int) async {
        lastLoadFailed = true
        let cached = try? await cache?.cached(.target(id: targetID))
        guard let cached, request > shownRequest, content == nil, !isNotFound else { return }

        shownRequest = request
        show(cached.value, fetchedAt: cached.fetchedAt)
        lastLoadFailed = true
    }

    /// Saves the target for offline use. One that set out before a sign-out
    /// is refused, and a cache that cannot be written only costs the copy.
    /// A later 404's forget reaches the cache actor after this store: the
    /// store is sent before the next answer can show, and both come from
    /// this main-actor model at the same priority, which the actor runs in
    /// the order sent.
    private func keep(_ detail: Components.Schemas.MeTargetDetail, since epoch: Cache.Epoch?) async {
        guard let cache, let epoch else { return }

        _ = try? await cache.store(detail, for: .target(id: targetID), since: epoch)
    }

    private enum Answer: Sendable {
        case target(Components.Schemas.MeTargetDetail)
        /// 404: the person may not view the target, or it is gone.
        case notFound
        case failed
    }

    /// An answer that cannot be read, whether the call threw or its body
    /// did not decode, is a failure, never a refusal.
    private nonisolated static func fetch(_ targetID: Int, using api: any StrideAPI) async -> Answer {
        do {
            switch try await api.getMyTarget(path: .init(id: targetID)) {
            case .ok(let response):
                return .target(try response.body.json.data)
            case .notFound:
                return .notFound
            default:
                return .failed
            }
        } catch {
            return .failed
        }
    }
}
