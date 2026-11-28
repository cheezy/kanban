import Foundation
import Observation
import StrideKit

/// What the read-only task screen shows of one task. It asks the API, keeps
/// each answer in the cache, which holds the last 20 tasks opened, and shows
/// the cached task with its fetch time while offline. A task the server no
/// longer has on the person's boards (a 404) says so, forgets its cached copy
/// and offers the task's page on the web; an archived one says it was archived.
@MainActor
@Observable
final class TaskDetailModel {
    let target: TaskTarget

    private(set) var content: TaskDetailContent?
    /// When the shown task was fetched, for the offline banner.
    private(set) var fetchedAt: Date?
    private(set) var isOnline = true
    /// The last request failed, so what shows may be out of date.
    private(set) var lastLoadFailed = false
    /// The server has no such task on the person's boards.
    private(set) var isGone = false
    /// Where the screen still has to scroll to, once the task shows.
    private(set) var scrollTarget: TaskScrollTarget?

    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let connectivity: Connectivity
    @ObservationIgnored private let now: @Sendable () -> Date

    /// Numbers each request, so an answer that set out before the one shown
    /// never replaces it, whichever arrives first.
    @ObservationIgnored private var requests = 0
    @ObservationIgnored private var shownRequest = 0

    init(
        target: TaskTarget,
        api: (any StrideAPI)?,
        cache: Cache? = nil,
        connectivity: Connectivity = .system,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.target = target
        self.api = api
        self.cache = cache
        self.connectivity = connectivity
        self.now = now
        scrollTarget = target.opensAtComments ? .comments : nil
    }

    // MARK: What the screen shows

    /// Offline, or the server could not be reached.
    var isOffline: Bool { !isOnline || lastLoadFailed }

    var offlineBanner: OfflineBannerContent? {
        guard isOffline, let fetchedAt, content != nil else { return nil }

        return OfflineBannerContent(fetchedAt: fetchedAt)
    }

    var state: TaskScreenState {
        if isGone { return .gone }
        if content != nil { return .task }
        return isOffline ? .nothingSaved : .loading
    }

    /// The task's page on the web, only ever on the Stride server: where a
    /// task the app cannot show, and comments older than the last 20, are.
    var webTaskURL: URL? {
        let url = StrideWeb.task(boardID: content?.boardID ?? target.boardID, taskID: target.taskID)
        return StrideWeb.isStridePage(url) ? url : nil
    }

    /// The task's page can open in the browser.
    var canOpenOnWeb: Bool { webTaskURL != nil }

    /// Where the screen scrolls now: the target, once a task shows to scroll
    /// in, and never while it loads, is gone or has nothing saved.
    var pendingScroll: TaskScrollTarget? {
        state == .task ? scrollTarget : nil
    }

    /// The screen scrolled to the comments; it does so once, on the first
    /// task shown.
    func didScroll() {
        scrollTarget = nil
    }

    // MARK: Loading

    /// Asks the server for the task, and keeps it. When the request fails, the
    /// task shown stays, or the cached one shows if nothing does yet.
    func load() async {
        requests += 1
        let request = requests
        guard let api else { return }

        let epoch = await cache?.epoch
        let answer = await Self.fetch(target.taskID, using: api)
        guard request > shownRequest else { return }

        switch answer {
        case .task(let detail):
            shownRequest = request
            show(detail, fetchedAt: now())
            await keep(detail, since: epoch)
        case .gone:
            shownRequest = request
            await vanish()
        case .failed:
            await fail(request: request)
        }
    }

    /// Follows the connection until the caller stops, asking again when it
    /// comes back so a task that changed while offline shows its new state.
    func observe() async {
        for await state in connectivity.states() {
            let cameBack = !isOnline && state == .online
            isOnline = state == .online
            if cameBack { await load() }
        }
    }

    // MARK: Helpers

    private func show(_ detail: Components.Schemas.MeTaskDetail, fetchedAt: Date) {
        content = TaskDetailContent(detail)
        self.fetchedAt = fetchedAt
        lastLoadFailed = false
        isGone = false
    }

    /// A 404: the task was deleted, moved off the person's boards, or their
    /// access went. The cached copy goes too, so it never reopens offline.
    private func vanish() async {
        isGone = true
        content = nil
        fetchedAt = nil
        lastLoadFailed = false
        scrollTarget = nil
        try? await cache?.forget(.task(taskID: target.taskID))
    }

    /// A failure says nothing about a task already shown, or one that went.
    /// The checks follow the cache read, since another answer may have shown
    /// a task, or found it gone, while it ran.
    private func fail(request: Int) async {
        lastLoadFailed = true
        let cached = try? await cache?.cached(.task(taskID: target.taskID))
        guard let cached, request > shownRequest, content == nil, !isGone else { return }

        shownRequest = request
        show(cached.value, fetchedAt: cached.fetchedAt)
        lastLoadFailed = true
    }

    /// Saves the task for offline use. One that set out before a sign-out is
    /// refused, and a cache that cannot be written only costs the copy.
    private func keep(_ detail: Components.Schemas.MeTaskDetail, since epoch: Cache.Epoch?) async {
        guard let cache, let epoch else { return }

        _ = try? await cache.store(detail, for: .task(taskID: target.taskID), since: epoch)
    }

    private enum Answer: Sendable {
        case task(Components.Schemas.MeTaskDetail)
        /// 404: no such task on a board the person holds access to.
        case gone
        case failed
    }

    private nonisolated static func fetch(_ taskID: Int, using api: any StrideAPI) async -> Answer {
        switch try? await api.getMyTask(path: .init(id: taskID)) {
        case .ok(let response):
            guard let detail = try? response.body.json.data else { return .failed }
            return .task(detail)
        case .notFound:
            return .gone
        default:
            return .failed
        }
    }
}
