import Foundation
import Observation
import StrideKit
import SwiftUI

/// What the Agents tab shows: the switch between its three sides, and on the
/// Agents side the person's agents, each with its status pill, its tasks and
/// their steps, the open goals they work on, and the goals whose after-goal
/// step failed, completed ones too. It asks the API, keeps each answer in the
/// cache, shows the cached roster with its fetch time while offline, and
/// replaces what it shows with each state the `me:agents` channel sends,
/// which is the API's whole answer, so an agent that claims a task while the
/// tab is open shows it at once. The channel sends nothing
/// when a light turns Quiet, nor for a heartbeat from an agent that was
/// neither Quiet nor Silent, so `minutePassed` ages the lights between two
/// answers, Silent too for when no push arrives, and reads the list before it
/// lets one turn. Nor does the channel say when an idle agent's time passes,
/// so the same minute moves it from Working now to `older`. The Targets side's
/// list is its own `TargetsModel`, and the Goals side's its own `GoalsModel`.
@MainActor
@Observable
final class AgentsModel {
    typealias Roster = Components.Schemas.MeAgents

    /// The side the switch shows.
    var side: AgentsSide = .agents

    /// The Working now rows: an agent has one, and one more for each session
    /// it has between tasks. An idle agent past its time is in `older`.
    private(set) var agents: [AgentRow] = []
    /// The idle agents under the line, nil while there is none.
    private(set) var older: OlderAgents?
    /// The list under the line is open. It stays so through each new answer,
    /// and while no agent stands under the line.
    private(set) var isOlderOpen = false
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
    /// Goals segment counts. `goals` is the Agents side's: the open goals the
    /// agents work on now, and the goals whose after-goal step failed.
    let goalList: GoalsModel

    @ObservationIgnored private let api: (any StrideAPI)?
    @ObservationIgnored private let cache: Cache?
    @ObservationIgnored private let live: (any LiveUpdating)?
    @ObservationIgnored private let connectivity: Connectivity
    @ObservationIgnored private let now: @Sendable () -> Date

    /// The answer shown, which says how each light ages.
    @ObservationIgnored private var roster: AgentRoster?
    /// Every row of that answer with its light as last judged, those of
    /// `agents` and of `older`.
    @ObservationIgnored private var judged: [AgentRow] = []
    /// When the list was last asked for, by anything.
    @ObservationIgnored private var lastAsked: Date?
    /// The read a light about to age set off, while it is on its way.
    @ObservationIgnored private var ageingRead: Task<Void, Never>?

    /// Bumped by each roster shown, so a fetch that set out before a live
    /// state arrived never replaces it.
    @ObservationIgnored private var version = 0
    /// Bumped by `forget()`, so an answer that set out before it is dropped.
    @ObservationIgnored private var session = 0
    /// Bumped by each request, so one a newer one overtook changes nothing.
    @ObservationIgnored private var requests = 0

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
        if showsWorkingNow || showsGoals { return .roster }
        if !hasAnswer { return isOffline ? .nothingSaved : .loading }
        return .empty
    }

    /// The agents working, waiting on a review or between tasks, for "3 of 4
    /// busy". It counts agents and not rows: one that builds a task while
    /// another of its sessions is between tasks is one busy agent. An agent
    /// under the line is not counted.
    var busyCount: Int { Set(agents.filter(\.isBusy).map(\.agentID)).count }

    /// "1 of 2 busy", beside the Working now heading. Nil when every agent
    /// stands under the line.
    var busySummary: LocalizedStringResource? {
        guard !agents.isEmpty else { return nil }

        return .agentsBusyCount(busy: String(busyCount), count: Set(agents.map(\.agentID)).count)
    }

    /// Working now shows while there is an agent to list, under the line too.
    var showsWorkingNow: Bool { !agents.isEmpty || older != nil }

    /// Opens or closes the list under the line.
    func toggleOlder() {
        isOlderOpen.toggle()
    }

    /// The goals section shows while an agent works on an open goal, or an
    /// after-goal step failed.
    var showsGoals: Bool { !goals.isEmpty }

    /// "Goals · 1 open", above the goals. A completed goal, listed because
    /// its after-goal step failed, is not counted.
    var goalsHeading: LocalizedStringResource { .goalsOpenCount(count: goals.count(where: { !$0.isDone })) }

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
    /// A read a light set off within the minute, as coming back to the app
    /// can, answers this one too; an older one is left to fail by itself.
    func load() async {
        if let ageingRead, wasJustAsked(at: now()) {
            await ageingRead.value
        } else {
            await askAnew()
        }
    }

    /// Asks past a light's read still on its way, which nothing joins again.
    private func askAnew() async {
        ageingRead = nil
        await ask(for: Asker(session: session, version: version))
    }

    /// Who a request is for and the roster that showed as it set out.
    private struct Asker: Equatable {
        let session: Int
        let version: Int
    }

    /// Asks for the roster. Only the newest request counts, and only while
    /// its asker's session and version hold: an answer or a failure after
    /// either moved on, or after a newer request set out, is dropped.
    private func ask(for asker: Asker) async {
        guard let api else {
            hasAnswer = true
            return
        }

        requests += 1
        let request = requests
        lastAsked = now()
        let epoch = await cache?.epoch
        guard let roster = await Self.fetch(using: api) else {
            await fail(request, for: asker)
            return
        }
        guard isCurrent(request, for: asker) else { return }

        show(roster, fetchedAt: now())
        await keep(roster, since: epoch)
    }

    /// The seconds between two reads a light about to age sets off: a minute,
    /// less the moment a minute's tick can come early.
    private static let readEvery: TimeInterval = 59

    private func wasJustAsked(at date: Date) -> Bool {
        guard let lastAsked else { return false }

        return abs(date.timeIntervalSince(lastAsked)) < Self.readEvery
    }

    /// Ages the lights on screen, which the list calls each minute it shows
    /// and as the app's `phase` changes, and does nothing in the background.
    /// A read on its way as the app goes there can die while the app sleeps,
    /// so nothing waits for it on coming back. A light about to turn Quiet or
    /// Silent has the list read first, one read for every row and at most one
    /// a minute, since its agent may have signalled and the channel says so
    /// only after a Quiet: the answer then says what it is, and a read that
    /// fails, or one still on its way a minute later, lets it age. The read
    /// is the model's own, so leaving the list while it is on its way does
    /// not fail it. An idle agent whose time passed goes under the line at
    /// once and waits for no read: no signal is missing, and one that works
    /// again is on the channel.
    func minutePassed(in phase: ScenePhase) async {
        guard phase != .background else {
            ageingRead = nil
            return
        }
        // The list went away as the minute passed.
        guard !Task.isCancelled, let roster else { return }

        let date = now()
        fold(at: date)
        guard isOnline, roster.hasAged(at: date) else {
            judge(at: date)
            return
        }
        // Asked within the minute: the lights hold until the next one.
        if wasJustAsked(at: date) { return }
        // The last read is still on its way, a minute later.
        guard ageingRead == nil else {
            judge(at: date)
            return
        }

        // Here, not only as the task starts, so a load before then joins it.
        lastAsked = date
        let asker = Asker(session: session, version: version)
        let read = Task { await ask(for: asker) }
        ageingRead = read
        await read.value
        if ageingRead == read { ageingRead = nil }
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
        ageingRead?.cancel()
        ageingRead = nil
        roster = nil
        lastAsked = nil
        side = .agents
        judged = []
        agents = []
        older = nil
        isOlderOpen = false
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
            // A new read: one still on its way set out on the old connection.
            if cameBack { await askAnew() }
        }
    }

    // MARK: Helpers

    private func show(_ answer: Roster, fetchedAt: Date, isSaved: Bool = false) {
        version += 1
        roster = AgentRoster(answer, receivedAt: fetchedAt, isSaved: isSaved)
        // As they were sent, but a saved list as old as it is.
        judge(at: isSaved ? now() : fetchedAt)
        goals = answer.goals.map(AgentGoalRow.init)
        self.fetchedAt = fetchedAt
        lastLoadFailed = false
        hasAnswer = true
    }

    /// Draws each light, and puts each agent in its list, as it stands at
    /// `date`.
    private func judge(at date: Date) {
        judged = roster?.rows(at: date) ?? []
        fold(at: date)
    }

    /// Splits the rows between Working now and the line at `date`, and leaves
    /// a list alone when nothing in it changed.
    private func fold(at date: Date) {
        let shown = judged.filter { !$0.isOlder(at: date) }
        if shown != agents { agents = shown }

        let folded = judged.filter { $0.isOlder(at: date) }
        let under = folded.isEmpty ? nil : roster?.idleHours.map { OlderAgents(rows: folded, hours: $0) }
        if under != older { older = under }
    }

    private func isCurrent(_ request: Int, for asker: Asker) -> Bool {
        request == requests && asker == Asker(session: session, version: version)
    }

    /// A failure after a newer roster showed, or a newer request set out,
    /// says nothing about the one shown.
    private func fail(_ request: Int, for asker: Asker) async {
        guard isCurrent(request, for: asker) else { return }

        lastLoadFailed = true
        // No newer signal came, so the lights age as far as the time says.
        judge(at: now())
        guard !hasAnswer, let cached = try? await cache?.cached(.agents) else { return }
        guard isCurrent(request, for: asker) else { return }

        show(cached.value, fetchedAt: cached.fetchedAt, isSaved: true)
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
