import Foundation
import Observation
import StrideKit

/// What the Agents tab shows: the switch between its three sides, and on the
/// Agents side the person's agents, each with its status pill, and the open
/// goals they work on. It asks the API, keeps each answer in the cache,
/// shows the cached roster with its fetch time while offline, and replaces
/// what it shows with each state the `me:agents` channel sends, which is the
/// API's whole answer, so an agent that claims a task while the tab is open
/// shows it at once. The Targets side's list is its own `TargetsModel`, and
/// the Goals side's its own `GoalsModel`.
@MainActor
@Observable
final class AgentsModel {
    typealias Roster = Components.Schemas.MeAgents

    /// The side the switch shows.
    var side: AgentsSide = .agents

    private(set) var agents: [AgentRow] = []
    private(set) var goals: [AgentGoalRow] = []
    /// When the shown roster was fetched, for the offline banner.
    private(set) var fetchedAt: Date?
    private(set) var isOnline = true
    /// The last request failed, so what shows may be out of date.
    private(set) var lastLoadFailed = false
    private(set) var hasAnswer = false

    /// The Targets side's list, which the switch's Targets segment counts.
    let targets: TargetsModel
    /// The Goals side's list of every goal, whose open goals the switch's
    /// Goals segment counts. `goals` is the Agents side's open goals the
    /// agents work on now.
    let goalList: GoalsModel

    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let live: (any LiveUpdating)?
    @ObservationIgnored private let connectivity: Connectivity
    @ObservationIgnored private let now: @Sendable () -> Date

    /// Bumped by each roster shown, so a fetch that set out before a live
    /// state arrived never replaces it.
    @ObservationIgnored private var version = 0
    /// Bumped by `forget()`, so an answer that set out before it is dropped.
    @ObservationIgnored private var session = 0

    init(
        api: (any StrideAPI)?,
        cache: Cache? = nil,
        live: (any LiveUpdating)? = nil,
        connectivity: Connectivity = .system,
        targets: TargetsModel? = nil,
        goalList: GoalsModel? = nil,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.targets = targets ?? TargetsModel(api: api, cache: cache, connectivity: connectivity, now: now)
        self.goalList = goalList ?? GoalsModel(api: api, cache: cache, connectivity: connectivity, now: now)
        self.api = api
        self.cache = cache
        self.live = live
        self.connectivity = connectivity
        self.now = now
    }

    // MARK: What the screen shows

    /// Offline, or the server could not be reached.
    var isOffline: Bool { !isOnline || lastLoadFailed }

    /// The roster shown is the server's latest, which the channel keeps current.
    var isLive: Bool { hasAnswer && !isOffline }

    var offlineBanner: OfflineBannerContent? {
        guard isOffline, let fetchedAt else { return nil }

        return OfflineBannerContent(fetchedAt: fetchedAt)
    }

    /// The offline banner for the side shown: each side's own list's.
    var sideBanner: OfflineBannerContent? {
        switch side {
        case .agents: offlineBanner
        case .targets: targets.offlineBanner
        case .goals: goalList.offlineBanner
        }
    }

    var state: AgentsState {
        if !agents.isEmpty || !goals.isEmpty { return .roster }
        if !hasAnswer { return isOffline ? .nothingSaved : .loading }
        return .empty
    }

    /// The agents working or waiting on a review, for "3 of 4 busy".
    var busyCount: Int { agents.filter(\.isBusy).count }

    /// "1 of 2 busy", beside the Working now heading.
    var busySummary: LocalizedStringResource {
        .agentsBusyCount(busy: String(busyCount), count: agents.count)
    }

    /// Working now shows while there is an agent to list.
    var showsWorkingNow: Bool { !agents.isEmpty }

    /// The goals section shows while an agent works on an open goal.
    var showsGoals: Bool { !goals.isEmpty }

    /// "Goals · 1 open", above the open goals.
    var goalsHeading: LocalizedStringResource { .goalsOpenCount(count: goals.count) }

    /// The count a side's segment shows: the targets on Targets, the Goals
    /// list's open goals on Goals, as its default filter shows, and none on
    /// Agents.
    func count(for side: AgentsSide) -> Int? {
        switch side {
        case .agents: nil
        case .targets: targets.count
        case .goals: goalList.count
        }
    }

    // MARK: Loading

    /// Asks the server for the roster, and keeps it. When the request fails,
    /// the roster shown stays, or the cached one shows if nothing does yet.
    func load() async {
        let asked = session
        let started = version
        guard let api else {
            hasAnswer = true
            return
        }

        let epoch = await cache?.epoch
        guard let roster = await Self.fetch(using: api) else {
            await fail(asked: asked, started: started)
            return
        }
        guard asked == session, started == version else { return }

        show(roster, fetchedAt: now())
        await keep(roster, since: epoch)
    }

    /// A pull to refresh: asks again for the side shown's own list.
    func refresh() async {
        switch side {
        case .agents: await load()
        case .targets: await targets.load()
        case .goals: await goalList.load()
        }
    }

    /// Follows the live roster and the connection, the targets' and the
    /// Goals list's too, until the caller stops.
    func observe() async {
        await withDiscardingTaskGroup { group in
            group.addTask { await self.followLive() }
            group.addTask { await self.followConnectivity() }
            group.addTask { await self.targets.observe() }
            group.addTask { await self.goalList.observe() }
        }
    }

    /// Drops everything shown, for a sign-out.
    func forget() {
        session += 1
        version += 1
        side = .agents
        agents = []
        goals = []
        fetchedAt = nil
        lastLoadFailed = false
        hasAnswer = false
        targets.forget()
        goalList.forget()
    }

    // MARK: Following

    /// Shows each live roster until a sign-out. The session and the cache's
    /// epoch are read before any update arrives, so a roster the channel
    /// buffered for the person who signed out is neither shown nor kept.
    /// Internal for tests.
    func followLive() async {
        guard let live else { return }

        let asked = session
        let epoch = await cache?.epoch
        for await update in await live.updates(of: .agents) {
            guard asked == session else { return }
            guard case .agents(let roster) = update else { continue }

            show(roster, fetchedAt: now())
            await keep(roster, since: epoch)
        }
    }

    private func followConnectivity() async {
        for await state in connectivity.states() {
            let cameBack = !isOnline && state == .online
            isOnline = state == .online
            if cameBack { await load() }
        }
    }

    // MARK: Helpers

    private func show(_ roster: Roster, fetchedAt: Date) {
        version += 1
        agents = roster.agents.map(AgentRow.init)
        goals = roster.goals.map(AgentGoalRow.init)
        self.fetchedAt = fetchedAt
        lastLoadFailed = false
        hasAnswer = true
    }

    /// A failure after a newer roster showed says nothing about the one shown.
    private func fail(asked: Int, started: Int) async {
        guard asked == session, started == version else { return }

        lastLoadFailed = true
        guard !hasAnswer, let cached = try? await cache?.cached(.agents) else { return }
        guard asked == session, started == version else { return }

        show(cached.value, fetchedAt: cached.fetchedAt)
        lastLoadFailed = true
    }

    /// Saves the roster for offline use. One that set out before a sign-out
    /// is refused, and a cache that cannot be written only costs the offline copy.
    private func keep(_ roster: Roster, since epoch: Cache.Epoch?) async {
        guard let cache, let epoch else { return }

        _ = try? await cache.store(roster, for: .agents, since: epoch)
    }

    private nonisolated static func fetch(using api: any StrideAPI) async -> Roster? {
        guard
            case .ok(let response) = try? await api.listMyAgents(),
            let roster = try? response.body.json.data
        else { return nil }

        return roster
    }
}
